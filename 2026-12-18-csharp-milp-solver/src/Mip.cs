using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;

namespace Pivot;

public sealed class Options
{
    public bool Cuts = true;
    public bool Heuristics = true;
    public bool StrongBranching = true;
    public bool Certify = true;
    public double TimeLimit = 600;
    public long NodeLimit = 10_000_000;
    public bool Verbose = true;
    public double RelGap = 1e-9;
}

public sealed class Result
{
    public string Status;            // optimal, infeasible, unbounded, time_limit, node_limit
    public double Objective = double.NaN;
    public double BestBound = double.NaN;
    public double[] X;
    public long Nodes, LpIterations;
    public int Cuts, CutRounds;
    public double RootBound = double.NaN, RootBoundAfterCuts = double.NaN;
    public double Seconds;
    public Certificate Cert;
    public string IncumbentFrom;
}

public static class Build
{
    public static LpSolver Lp(Model M, double[] lbOv = null, double[] ubOv = null)
    {
        int n = M.NumVars, m = M.NumRows;
        var rows = new List<(int, double)>[m];
        for (int i = 0; i < m; i++) rows[i] = M.Rows[i].Select(t => (t.col, t.val.ToDouble())).ToList();
        var lb = new double[n + m]; var ub = new double[n + m]; var c = new double[n + m];
        for (int j = 0; j < n; j++)
        {
            lb[j] = lbOv?[j] ?? Model.D(M.Lb[j], double.NegativeInfinity);
            ub[j] = ubOv?[j] ?? Model.D(M.Ub[j], double.PositiveInfinity);
            double cj = M.Cost[j].ToDouble();
            c[j] = M.Maximize ? -cj : cj;
        }
        for (int i = 0; i < m; i++) { lb[n + i] = Model.D(M.RowLo[i], double.NegativeInfinity); ub[n + i] = Model.D(M.RowHi[i], double.PositiveInfinity); }
        return new LpSolver(n, rows, lb, ub, c);
    }
}

/// <summary>
/// LP-based branch and cut: root Gomory mixed-integer cuts, fractional diving and
/// rounding heuristics, reliability branching (pseudocosts initialised by strong
/// branching on dual-simplex probes), best-bound search with plunging, and
/// dual-simplex warm starts from the parent basis at every node.
/// </summary>
public sealed class MipSolver
{
    readonly Model M;
    readonly Options O;
    LpSolver lp;
    readonly int n, m0;
    bool[] intVar;          // per LP variable (structural or row variable of an original row)
    double[] rootLb, rootUb;
    double incObj = double.PositiveInfinity;   // internal (minimisation) sense
    double[] inc;
    string incFrom;
    bool objIntegral;
    readonly double[] pcDown, pcUp; readonly int[] pcDownN, pcUpN;
    readonly Stopwatch sw = Stopwatch.StartNew();
    long nodes;
    double lastLog;
    public Result R = new();

    sealed class Node
    {
        public double Bound;
        public int Depth;
        public (int j, double lb, double ub)[] Changes;
        public LpSolver.State Basis;
        public long Id;
    }

    double[] checkSol;
    readonly Dictionary<object, string> lastCutInfo = new();

    public MipSolver(Model model, Options opt)
    {
        var cs = Environment.GetEnvironmentVariable("PIVOT_CHECK_SOL");
        if (cs != null) checkSol = System.IO.File.ReadAllLines(cs).Select(double.Parse).ToArray();
        M = model; O = opt; n = model.NumVars; m0 = model.NumRows;
        pcDown = new double[n]; pcUp = new double[n]; pcDownN = new int[n]; pcUpN = new int[n];
    }

    double Sense(double v) => M.Maximize ? -v : v;
    double Off => M.ObjOffset.ToDouble();

    void Log(string s) { if (O.Verbose) Console.Error.WriteLine(s); }

    public Result Solve()
    {
        lp = Build.Lp(M);
        bool isMip = M.IsInt.Any(b => b);
        intVar = new bool[n + m0];
        for (int j = 0; j < n; j++) intVar[j] = M.IsInt[j];
        for (int i = 0; i < m0; i++)
            intVar[n + i] = M.Rows[i].Count > 0 && M.Rows[i].All(t => M.IsInt[t.col] && t.val.IsInteger);
        // integer variables get integral bounds
        for (int j = 0; j < n; j++) if (M.IsInt[j])
        {
            lp.lb[j] = Math.Ceiling(lp.lb[j] - 1e-9); lp.ub[j] = Math.Floor(lp.ub[j] + 1e-9);
        }
        objIntegral = isMip && Enumerable.Range(0, n).All(j => M.Cost[j].IsZero || (M.IsInt[j] && M.Cost[j].IsInteger));

        var st = lp.Solve();
        R.LpIterations = lp.Iterations;
        if (st == LpStatus.Unbounded && isMip)
        {
            // an unbounded relaxation makes the MIP unbounded iff it has an integer point (rational data):
            // look for one with the objective switched off
            feasibilityOnly = true;
            unboundedRay = (lp.RayVar, lp.RayDir);
            unboundedBasis = lp.Save(false);
            Array.Clear(lp.cost, 0, lp.cost.Length);
            st = lp.Solve();
        }
        if (st != LpStatus.Optimal)
        {
            Finish(st == LpStatus.Infeasible ? "infeasible" : st == LpStatus.Unbounded ? "unbounded" : "iteration_limit", st, null);
            return R;
        }
        double rootObj = lp.Objective();
        R.RootBound = Sense(rootObj) + Off;
        if (!isMip)
        {
            R.Objective = Sense(rootObj) + Off; R.BestBound = R.Objective;
            R.X = lp.x.Take(n).ToArray();
            Finish("optimal", st, lp.Save(false));
            return R;
        }
        Log($"root LP {R.RootBound:G12}  ({lp.Iterations} iterations, {sw.Elapsed.TotalSeconds:F2}s)");
        TryRounding("rounding");
        if (O.Cuts && lp.cost.Any(c => c != 0)) RootCuts();   // cuts cannot move the bound of a feasibility problem
        R.RootBoundAfterCuts = Sense(lp.Objective()) + Off;
        rootLb = (double[])lp.lb.Clone(); rootUb = (double[])lp.ub.Clone();
        if (O.Heuristics) Dive();
        BranchAndBound();
        R.Nodes = nodes; R.LpIterations = lp.Iterations;
        return R;
    }

    // ---------------- integrality helpers ----------------

    static double Frac(double v) => v - Math.Floor(v);
    static bool IsIntegral(double v) => Math.Abs(v - Math.Round(v)) <= 1e-6;

    int FractionalCount()
    {
        int c = 0;
        for (int j = 0; j < n; j++) if (M.IsInt[j] && !IsIntegral(lp.x[j])) c++;
        return c;
    }

    bool PointFeasible(double[] xs)
    {
        for (int j = 0; j < n; j++)
        {
            if (xs[j] < rootOrLb(j) - 1e-6 || xs[j] > rootOrUb(j) + 1e-6) return false;
            if (M.IsInt[j] && !IsIntegral(xs[j])) return false;
        }
        for (int i = 0; i < m0; i++)
        {
            double s = 0, mag = 0;
            foreach (var (c, v) in lp.rows[i]) { s += v * xs[c]; mag += Math.Abs(v * xs[c]); }
            double lo = lp.lb[n + i], hi = lp.ub[n + i];
            double tol = 1e-6 + 1e-9 * mag;
            if (s < lo - tol * (1 + Math.Abs(lo)) || s > hi + tol * (1 + Math.Abs(hi))) return false;
        }
        return true;
    }
    double rootOrLb(int j) => Model.D(M.Lb[j], double.NegativeInfinity);
    double rootOrUb(int j) => Model.D(M.Ub[j], double.PositiveInfinity);

    double ObjOf(double[] xs) { double s = 0; for (int j = 0; j < n; j++) s += lp.cost[j] * xs[j]; return s; }

    bool NewIncumbent(double[] xs, string from, bool checkedUnrounded = false)
    {
        var r = (double[])xs.Clone();
        for (int j = 0; j < n; j++) if (M.IsInt[j]) r[j] = Math.Round(r[j]);
        // a point from the fixed-integer LP was checked before rounding: its integers sit within
        // 1e-9 of the fixed values, and the exact certificate re-solves the continuous part anyway
        if (!(checkedUnrounded ? PointFeasible(xs) : PointFeasible(r))) return false;
        double o = ObjOf(r);
        if (o < incObj - 1e-9 * (1 + Math.Abs(o)))
        {
            incObj = o; inc = r; incFrom = from;
            Log($"  incumbent {Sense(o) + Off:G12} from {from} (node {nodes}, {sw.Elapsed.TotalSeconds:F2}s)");
            return true;
        }
        return false;
    }

    void TryRounding(string from)
    {
        var r = lp.x.Take(n).ToArray();
        NewIncumbent(r, from);
    }

    double PruneLimit()
    {
        if (double.IsPositiveInfinity(incObj)) return double.PositiveInfinity;
        if (objIntegral) return incObj - 1 + 1e-6;
        return incObj - Math.Max(1e-9, O.RelGap * Math.Abs(incObj));
    }

    // ---------------- Gomory mixed-integer cuts ----------------

    void RootCuts()
    {
        double prev = lp.Objective();
        int total = 0, maxTotal = Math.Max(60, Math.Min(2 * m0, 400));
        int stallRounds = 0;
        for (int round = 0; round < 20 && total < maxTotal; round++)
        {
            var cuts = new List<(List<(int, double)> coefs, double rhs, double eff)>();
            for (int r = 0; r < lp.m; r++)
            {
                int k = lp.head[r];
                if (k >= n + m0 || !intVar[k]) continue;
                double v = lp.x[k];
                double f0 = Frac(v);
                if (f0 < 0.005 || f0 > 0.995) continue;
                var cut = Gmi(r, f0);
                if (cut != null) cuts.Add(cut.Value);
            }
            if (cuts.Count == 0) break;
            // keep the most efficacious, skip near-parallel ones
            var chosen = new List<(List<(int, double)> coefs, double rhs, double eff)>();
            foreach (var c in cuts.OrderByDescending(c => c.eff))
            {
                if (chosen.Count >= 100 || total + chosen.Count >= maxTotal) break;
                bool parallel = false;
                foreach (var d in chosen) if (Parallelism(c.coefs, d.coefs) > 0.999) { parallel = true; break; }
                if (!parallel) chosen.Add(c);
            }
            if (checkSol != null)
                foreach (var c in chosen)
                {
                    double act = 0; foreach (var (j, v) in c.coefs) act += v * checkSol[j];
                    if (act < c.rhs - 1e-6 * (1 + Math.Abs(c.rhs))) Log($"  !! cut violated by reference solution: {act} < {c.rhs} ({lastCutInfo[c.coefs]})");
                }
            foreach (var c in chosen) lp.AddRow(c.coefs, c.rhs, double.PositiveInfinity);
            total += chosen.Count;
            R.CutRounds = round + 1;
            var st = lp.Solve();
            if (st != LpStatus.Optimal) { Log("  cut LP not optimal; stopping cuts"); break; }
            double now = lp.Objective();
            TryRounding("rounding");
            Log($"  cut round {round + 1}: +{chosen.Count} cuts, bound {Sense(now) + Off:G12}");
            if (now - prev < 1e-4 * Math.Max(1, Math.Abs(prev))) { if (++stallRounds >= 3) break; } else stallRounds = 0;
            prev = now;
            if (FractionalCount() == 0) break;
        }
        int dropped = lp.DropBasicRows(i => i >= m0);
        if (dropped > 0) { lp.Solve(); Log($"  dropped {dropped} non-binding cuts, {lp.m - m0} remain"); }
        R.Cuts = total;
    }

    static double Parallelism(List<(int, double)> a, List<(int, double)> b)
    {
        var d = new Dictionary<int, double>();
        double na = 0, nb = 0, dot = 0;
        foreach (var (j, v) in a) { d[j] = v; na += v * v; }
        foreach (var (j, v) in b) { nb += v * v; if (d.TryGetValue(j, out var w)) dot += v * w; }
        return Math.Abs(dot) / Math.Sqrt(na * nb);
    }

    (List<(int, double)>, double, double)? Gmi(int r, double f0)
    {
        var rho = lp.BinvRow(r);
        var g = new Dictionary<int, double>();
        double rhs = 1;   // sum pi_j t_j >= 1, then substitute t_j
        void AddStruct(int j, double coef) { g[j] = (g.TryGetValue(j, out var o) ? o : 0) + coef; }
        int N = lp.N;
        for (int k = 0; k < N; k++)
        {
            byte s = lp.stat[k];
            if (s == LpSolver.Basic) continue;
            double a = lp.RowAlpha(rho, k);
            if (Math.Abs(a) < 1e-11) continue;
            if (lp.lb[k] == lp.ub[k]) continue;    // fixed: t_j == 0
            if (s == LpSolver.IsFree) return null;
            double ap = s == LpSolver.AtLower ? a : -a;
            bool isInt = k < n + m0 && intVar[k];
            double pi;
            if (isInt)
            {
                double fj = Frac(ap);
                if (fj < 1e-12 || fj > 1 - 1e-12) continue;
                pi = fj <= f0 ? fj / f0 : (1 - fj) / (1 - f0);
            }
            else pi = ap >= 0 ? ap / f0 : -ap / (1 - f0);
            if (pi == 0) continue;
            // t = x_k - lb (at lower) or ub - x_k (at upper); x_k for a row variable is a_i.x
            double sign = s == LpSolver.AtLower ? 1 : -1;
            double bnd = s == LpSolver.AtLower ? lp.lb[k] : lp.ub[k];
            rhs += sign * pi * bnd;
            if (k < n) AddStruct(k, sign * pi);
            else foreach (var (j, v) in lp.rows[k - n]) AddStruct(j, sign * pi * v);
        }
        // clean tiny coefficients by relaxing the rhs over the variable's box
        var coefs = new List<(int, double)>();
        double maxAbs = 0, minAbs = double.PositiveInfinity;
        foreach (var (j, v) in g)
        {
            if (Math.Abs(v) < 1e-9)
            {
                if (v == 0) continue;
                double l = lp.lb[j], u = lp.ub[j];
                if (double.IsInfinity(l) || double.IsInfinity(u)) return null;
                rhs -= Math.Max(v * l, v * u);
                continue;
            }
            coefs.Add((j, v)); maxAbs = Math.Max(maxAbs, Math.Abs(v)); minAbs = Math.Min(minAbs, Math.Abs(v));
        }
        if (coefs.Count == 0 || maxAbs / minAbs > 1e6) return null;
        rhs -= 1e-9 * Math.Max(1, Math.Abs(rhs));  // safety
        double act = 0, norm = 0;
        foreach (var (j, v) in coefs) { act += v * lp.x[j]; norm += v * v; }
        double eff = (rhs - act) / Math.Sqrt(norm);
        if (eff < 1e-6) return null;
        if (checkSol != null) lastCutInfo[coefs] = $"row of {(lp.head[r] < n ? M.VarNames[lp.head[r]] : "rowvar " + (lp.head[r] - n))} f0={f0}";
        return (coefs, rhs, eff);
    }

    // ---------------- diving heuristic ----------------

    void Dive()
    {
        var save = lp.Save();
        var lb0 = (double[])lp.lb.Clone(); var ub0 = (double[])lp.ub.Clone();
        int steps = 0;
        while (steps++ < 4 * n + 10)
        {
            int best = -1; double bf = 1;
            for (int j = 0; j < n; j++)
            {
                if (!M.IsInt[j]) continue;
                double v = lp.x[j];
                double f = Math.Abs(v - Math.Round(v));
                if (f > 1e-6 && f < bf) { bf = f; best = j; }
            }
            if (best < 0) { NewIncumbent(lp.x.Take(n).ToArray(), "diving"); break; }
            double vOrig = lp.x[best];
            double val = Math.Round(vOrig);
            lp.lb[best] = val; lp.ub[best] = val;
            var st = lp.Dual(20000, PruneLimit());
            if (st == LpStatus.Unbounded || st == LpStatus.IterationLimit) st = lp.Primal(20000);
            if (st != LpStatus.Optimal)
            {
                double other = vOrig > val ? val + 1 : val - 1;
                lp.lb[best] = Math.Max(lb0[best], Math.Min(other, ub0[best])); lp.ub[best] = lp.lb[best];
                st = lp.Dual(20000, PruneLimit());
                if (st == LpStatus.Unbounded || st == LpStatus.IterationLimit) st = lp.Primal(20000);
                if (st != LpStatus.Optimal) break;
            }
        }
        Array.Copy(lb0, lp.lb, lb0.Length); Array.Copy(ub0, lp.ub, ub0.Length);
        lp.Restore(save);
    }

    // ---------------- branch and bound ----------------

    void ApplyBounds((int j, double lb, double ub)[] changes)
    {
        Array.Copy(rootLb, lp.lb, n); Array.Copy(rootUb, lp.ub, n);
        foreach (var (j, l, u) in changes) { lp.lb[j] = l; lp.ub[j] = u; }
    }

    LpStatus SolveNodeLp(double cutoff)
    {
        var st = lp.Dual(200000, cutoff);
        if (st == LpStatus.Unbounded || st == LpStatus.IterationLimit) st = lp.Primal(500000);
        return st;
    }

    int SelectBranchVar(int depth, out double downObj, out double upObj)
    {
        downObj = upObj = double.NaN;
        double obj = lp.Objective();
        var cands = new List<int>();
        for (int j = 0; j < n; j++) if (M.IsInt[j] && !IsIntegral(lp.x[j])) cands.Add(j);
        double avgD = Avg(pcDown, pcDownN), avgU = Avg(pcUp, pcUpN);
        double Score(int j)
        {
            double f = Frac(lp.x[j]);
            double d = pcDownN[j] > 0 ? pcDown[j] / pcDownN[j] : avgD;
            double u = pcUpN[j] > 0 ? pcUp[j] / pcUpN[j] : avgU;
            return Math.Max(d * f, 1e-6) * Math.Max(u * (1 - f), 1e-6);
        }
        int best = -1; double bestScore = -1;
        if (O.StrongBranching && depth < 12)
        {
            var unreliable = cands.Where(j => Math.Min(pcDownN[j], pcUpN[j]) < 2)
                                  .OrderBy(j => Math.Abs(Frac(lp.x[j]) - 0.5)).Take(8).ToList();
            if (unreliable.Count > 0)
            {
                var save = lp.Save();
                foreach (int j in unreliable)
                {
                    double v = lp.x[j], f = Frac(v);
                    double l0 = lp.lb[j], u0 = lp.ub[j];
                    lp.ub[j] = Math.Floor(v);
                    var sd = lp.Dual(40, PruneLimit());
                    double od = sd == LpStatus.Infeasible || sd == LpStatus.Cutoff ? double.PositiveInfinity : lp.LastDualPerturbed && sd != LpStatus.Optimal ? obj : lp.Objective();
                    lp.ub[j] = u0; lp.Restore(save);
                    lp.lb[j] = Math.Ceiling(v);
                    var su = lp.Dual(40, PruneLimit());
                    double ou = su == LpStatus.Infeasible || su == LpStatus.Cutoff ? double.PositiveInfinity : lp.LastDualPerturbed && su != LpStatus.Optimal ? obj : lp.Objective();
                    lp.lb[j] = l0; lp.Restore(save);
                    if (!double.IsPositiveInfinity(od) && sd == LpStatus.Optimal) { pcDown[j] += Math.Max(0, od - obj) / f; pcDownN[j]++; }
                    if (!double.IsPositiveInfinity(ou) && su == LpStatus.Optimal) { pcUp[j] += Math.Max(0, ou - obj) / (1 - f); pcUpN[j]++; }
                    double gd = Math.Max(1e-6, Math.Min(od, 1e30) - obj), gu = Math.Max(1e-6, Math.Min(ou, 1e30) - obj);
                    double sc = gd * gu;
                    if (sc > bestScore) { bestScore = sc; best = j; downObj = od; upObj = ou; }
                }
            }
        }
        foreach (int j in cands)
        {
            double s = Score(j);
            if (s > bestScore) { bestScore = s; best = j; downObj = upObj = double.NaN; }
        }
        return best;
    }

    static double Avg(double[] s, int[] c)
    {
        double t = 0; int k = 0;
        for (int i = 0; i < s.Length; i++) if (c[i] > 0) { t += s[i] / c[i]; k++; }
        return k > 0 ? t / k : 1;
    }

    void BranchAndBound()
    {
        var open = new PriorityQueue<Node, (double, long)>();
        long ids = 0;
        var root = new Node { Bound = lp.Objective(), Depth = 0, Changes = Array.Empty<(int, double, double)>(), Basis = lp.Save(false), Id = ids++ };
        Node current = root;
        bool exhausted = true;
        double globalBound = root.Bound;
        while (true)
        {
            if (current == null)
            {
                // drop pruned nodes, pick best bound
                while (open.Count > 0 && open.Peek().Bound > PruneLimit()) open.Dequeue();
                if (open.Count == 0) break;
                current = open.Dequeue();
            }
            if (feasibilityOnly && inc != null) break;
            if (sw.Elapsed.TotalSeconds > O.TimeLimit || nodes >= O.NodeLimit) { exhausted = false; open.Enqueue(current, (current.Bound, current.Id)); break; }
            nodes++;
            var node = current; current = null;
            if (node.Bound > PruneLimit()) continue;
            ApplyBounds(node.Changes);
            lp.Restore(node.Basis);
            bool holdsRef = checkSol != null && Enumerable.Range(0, n).All(j => checkSol[j] >= lp.lb[j] - 1e-6 && checkSol[j] <= lp.ub[j] + 1e-6);
            var st = SolveNodeLp(PruneLimit());
            if (st == LpStatus.IterationLimit) { st = lp.Primal(2_000_000); }
            if (holdsRef && st == LpStatus.Optimal && lp.Objective() > ObjOf(checkSol) + 1e-6 * Math.Abs(ObjOf(checkSol)))
                Log($"  !! node {nodes} LP obj {lp.Objective()} exceeds reference objective {ObjOf(checkSol)}; primalFeas={lp.PrimalFeasible()} dualFeas={lp.DualFeasible(1e-7)} dualFeasLoose={lp.DualFeasible(1e-3)}");
            if (holdsRef && (st != LpStatus.Optimal || lp.Objective() > PruneLimit()))
            {
                double refObj = ObjOf(checkSol);
                Log($"  !! node {nodes} containing the reference solution pruned: st={st} obj={(st == LpStatus.Optimal ? lp.Objective() : double.NaN)} ref={refObj} limit={PruneLimit()} depth={node.Depth}");
                var st2 = lp.Primal(); Log($"     re-solve with primal: {st2} {lp.Objective()}  primalFeas={lp.PrimalFeasible()} dualFeas={lp.DualFeasible(1e-7)}");
            }
            if (st != LpStatus.Optimal) continue;   // infeasible or cut off
            double obj = lp.Objective();
            if (obj > PruneLimit()) continue;
            // pseudocost update from the branching that created this node
            if (node.Changes.Length > 0 && parentInfo.TryGetValue(node.Id, out var pinfo))
            {
                double gain = Math.Max(0, obj - pinfo.parentObj);
                if (pinfo.up) { pcUp[pinfo.j] += gain / (1 - pinfo.f); pcUpN[pinfo.j]++; }
                else { pcDown[pinfo.j] += gain / pinfo.f; pcDownN[pinfo.j]++; }
                parentInfo.Remove(node.Id);
            }
            bool forceBranch = false;
            if (FractionalCount() == 0)
            {
                if (NewIncumbent(lp.x.Take(n).ToArray(), nodes == 1 ? "root LP" : "node LP") || RoundedFeasible()) continue;
                // integral only within tolerance and rounding breaks a row (big-M): fix the integers and re-solve
                if (FixIntegersAndSolve(nodes == 1 ? "root LP (fixed)" : "node LP (fixed)")) continue;
                forceBranch = true;
            }
            if (O.Heuristics) TryRounding("rounding");
            if (O.Heuristics && nodes % 200 == 0) Dive();
            double t = sw.Elapsed.TotalSeconds;
            if (t - lastLog > 1.0)
            {
                lastLog = t;
                double lbd = Math.Min(obj, open.Count > 0 ? open.UnorderedItems.Min(e => e.Element.Bound) : obj);
                Log($"  nodes {nodes,8}  open {open.Count,7}  incumbent {(inc == null ? "-" : (Sense(incObj) + Off).ToString("G10")),14}  bound {Sense(lbd) + Off:G10}  {t:F1}s");
            }
            int j;
            double dObj = double.NaN, uObj = double.NaN;
            if (forceBranch)
            {
                j = -1; double bf = 0;
                for (int k = 0; k < n; k++) if (M.IsInt[k]) { double f0 = Math.Abs(lp.x[k] - Math.Round(lp.x[k])); if (f0 > bf) { bf = f0; j = k; } }
                if (j < 0) continue;
                // split around the nearest integer so both children exclude the current point
                double v0 = lp.x[j], rI = Math.Round(v0);
                double split = v0 >= rI ? rI + 0.5 : rI - 0.5;
                lp.x[j] = split;
            }
            else j = SelectBranchVar(node.Depth, out dObj, out uObj);
            double v = lp.x[j];
            var basis = lp.Save(false);
            var down = node.Changes.Append((j, lp.lb[j], Math.Floor(v))).ToArray();
            var up = node.Changes.Append((j, Math.Ceiling(v), lp.ub[j])).ToArray();
            var nd = new Node { Bound = double.IsNaN(dObj) ? obj : Math.Max(obj, dObj), Depth = node.Depth + 1, Changes = down, Basis = basis, Id = ids++ };
            var nu = new Node { Bound = double.IsNaN(uObj) ? obj : Math.Max(obj, uObj), Depth = node.Depth + 1, Changes = up, Basis = basis, Id = ids++ };
            double f = Frac(v);
            parentInfo[nd.Id] = (j, f, obj, false);
            parentInfo[nu.Id] = (j, f, obj, true);
            // plunge into the child on the rounding side, queue the other
            Node first = f >= 0.5 ? nu : nd, second = f >= 0.5 ? nd : nu;
            if (first.Bound > PruneLimit()) { first = second; second = null; }
            if (second != null && second.Bound <= PruneLimit()) open.Enqueue(second, (second.Bound, second.Id));
            if (first.Bound <= PruneLimit()) current = first;
        }
        if (feasibilityOnly)
        {
            R.Seconds = sw.Elapsed.TotalSeconds; R.LpIterations = lp.Iterations; R.Nodes = nodes;
            if (inc != null)
            {
                R.Status = "unbounded"; R.X = inc;
                R.Cert = new Certificate { Ok = false, Kind = "unbounded", Detail = "integer point found and the LP relaxation has an improving ray (not exactly certified)" };
                if (O.Certify)
                {
                    var xs = inc.Select((v, j) => M.IsInt[j] ? new Rational((long)Math.Round(v)) : Rational.FromDouble(v)).ToArray();
                    var cf = new Certifier(M);
                    string err = null;
                    if (Enumerable.Range(0, n).Any(j => !M.IsInt[j]))
                    {
                        // continuous part: an exact basic point of the feasibility LP with the integers fixed
                        var lbo = new Rational?[n]; var ubo = new Rational?[n]; var lbd = new double[n]; var ubd = new double[n];
                        for (int j = 0; j < n; j++)
                        {
                            if (M.IsInt[j]) { lbo[j] = ubo[j] = xs[j]; lbd[j] = ubd[j] = xs[j].ToDouble(); }
                            else { lbo[j] = M.Lb[j]; ubo[j] = M.Ub[j]; lbd[j] = Model.D(M.Lb[j], double.NegativeInfinity); ubd[j] = Model.D(M.Ub[j], double.PositiveInfinity); }
                        }
                        var sub = Build.Lp(M, lbd, ubd);
                        Array.Clear(sub.cost, 0, sub.cost.Length);
                        if (sub.Solve() == LpStatus.Optimal)
                        {
                            var pt = new Certifier(M, lbo, ubo).BasisPoint(sub.head, sub.stat, out err);
                            if (pt != null) xs = pt;
                        }
                        else err = "fixed-integer LP infeasible";
                    }
                    err ??= cf.CheckPoint(xs, true);
                    string rayErr = cf.Ray(unboundedBasis.Head, unboundedRay.Item1, unboundedRay.Item2, out string slope);
                    if (err == null && rayErr == null)
                    { R.Cert.Ok = true; R.Cert.Detail = $"exact integer point plus an exact rational recession ray (objective slope {slope}); scaled to an integer step it gives integer points of unbounded objective"; }
                    else R.Cert.Detail = "certificate check failed: " + (err ?? rayErr);
                }
            }
            else R.Status = exhausted ? "infeasible" : (sw.Elapsed.TotalSeconds > O.TimeLimit ? "time_limit" : "node_limit");
            return;
        }
        if (exhausted)
        {
            if (inc == null) { Finish("infeasible", LpStatus.Infeasible, null); return; }
            R.BestBound = Sense(incObj) + Off;
            FinishMip("optimal");
        }
        else
        {
            double lbd = open.Count > 0 ? open.UnorderedItems.Min(e => e.Element.Bound) : incObj;
            R.BestBound = Sense(Math.Min(lbd, incObj)) + Off;
            if (inc == null) { R.Status = sw.Elapsed.TotalSeconds > O.TimeLimit ? "time_limit" : "node_limit"; R.Seconds = sw.Elapsed.TotalSeconds; return; }
            FinishMip(sw.Elapsed.TotalSeconds > O.TimeLimit ? "time_limit" : "node_limit");
        }
    }

    readonly Dictionary<long, (int j, double f, double parentObj, bool up)> parentInfo = new();
    bool feasibilityOnly;
    (int, int) unboundedRay;
    LpSolver.State unboundedBasis;

    bool RoundedFeasible()
    {
        var r = lp.x.Take(n).Select((v, j) => M.IsInt[j] ? Math.Round(v) : v).ToArray();
        return PointFeasible(r) && ObjOf(r) >= incObj - 1e-9 * (1 + Math.Abs(incObj));
    }

    /// <summary>Fix every integer at its rounded LP value and re-optimise the continuous part.</summary>
    bool FixIntegersAndSolve(string from)
    {
        var save = lp.Save();
        var lb0 = (double[])lp.lb.Clone(); var ub0 = (double[])lp.ub.Clone();
        for (int j = 0; j < n; j++) if (M.IsInt[j]) { double r = Math.Round(lp.x[j]); lp.lb[j] = r; lp.ub[j] = r; }
        lp.ComputeBasics();
        var st = lp.Dual(200000);
        if (st == LpStatus.Unbounded || st == LpStatus.IterationLimit) st = lp.Primal(500000);
        bool ok = st == LpStatus.Optimal && PointFeasible(lp.x.Take(n).ToArray());
        if (ok) NewIncumbent(lp.x.Take(n).ToArray(), from, true);
        Array.Copy(lb0, lp.lb, lb0.Length); Array.Copy(ub0, lp.ub, ub0.Length);
        lp.Restore(save);
        return ok;
    }

    void FinishMip(string status)
    {
        R.Status = status; R.Nodes = nodes;
        R.Objective = Sense(incObj) + Off; R.X = inc; R.IncumbentFrom = incFrom;
        R.Seconds = sw.Elapsed.TotalSeconds; R.LpIterations = lp.Iterations;
        if (!O.Certify) return;
        // exact check: integers rounded; continuous part re-solved and certified with integers fixed
        var cert = new Certifier(M);
        bool anyCont = Enumerable.Range(0, n).Any(j => !M.IsInt[j]);
        if (!anyCont)
        {
            var xs = inc.Select(v => new Rational((long)Math.Round(v))).ToArray();
            string err = cert.CheckPoint(xs, true);
            R.Cert = new Certificate { Ok = err == null, Kind = "feasible", X = xs, Objective = err == null ? cert.Objective(xs) : null,
                Detail = err ?? "incumbent satisfies every row and bound exactly" };
            if (R.Cert.Ok) R.Objective = R.Cert.Objective.Value.ToDouble();
        }
        else
        {
            var lbo = new Rational?[n]; var ubo = new Rational?[n];
            var lbd = new double[n]; var ubd = new double[n];
            for (int j = 0; j < n; j++)
            {
                if (M.IsInt[j]) { var r = new Rational((long)Math.Round(inc[j])); lbo[j] = r; ubo[j] = r; lbd[j] = ubd[j] = Math.Round(inc[j]); }
                else { lbo[j] = M.Lb[j]; ubo[j] = M.Ub[j]; lbd[j] = Model.D(M.Lb[j], double.NegativeInfinity); ubd[j] = Model.D(M.Ub[j], double.PositiveInfinity); }
            }
            var sub = Build.Lp(M, lbd, ubd);
            var st = sub.Solve();
            if (st == LpStatus.Optimal)
            {
                var c2 = new Certifier(M, lbo, ubo).Optimal(sub.head, sub.stat);
                c2.Kind = "feasible";
                if (c2.Ok) c2.Detail = "integers fixed at the incumbent; the continuous LP that remains is certified optimal in exact arithmetic";
                R.Cert = c2;
                if (c2.Ok) R.Objective = c2.Objective.Value.ToDouble();
            }
            else R.Cert = new Certificate { Ok = false, Kind = "feasible", Detail = "fixed-integer LP not optimal: " + st };
        }
    }

    void Finish(string status, LpStatus st, LpSolver.State _)
    {
        R.Status = status; R.Seconds = sw.Elapsed.TotalSeconds; R.LpIterations = lp.Iterations; R.Nodes = nodes;
        if (!O.Certify) return;
        // root-level certificates (before any cut was added, so the LP equals the model's relaxation)
        if (lp.m != m0) return;
        var cert = new Certifier(M, null, null);
        bool isMip = M.IsInt.Any(b => b);
        // integer bounds were rounded; certify against the rounded bounds for MIPs
        if (isMip)
        {
            var lbo = new Rational?[n]; var ubo = new Rational?[n];
            for (int j = 0; j < n; j++)
            {
                lbo[j] = double.IsNegativeInfinity(lp.lb[j]) ? null : Rational.FromDouble(lp.lb[j]);
                ubo[j] = double.IsPositiveInfinity(lp.ub[j]) ? null : Rational.FromDouble(lp.ub[j]);
                if (!M.IsInt[j]) { lbo[j] = M.Lb[j]; ubo[j] = M.Ub[j]; }
            }
            cert = new Certifier(M, lbo, ubo);
        }
        if (status == "infeasible" && lp.CrossedBound >= 0)
        {
            int k = lp.CrossedBound;
            R.Cert = new Certificate { Ok = true, Kind = "infeasible",
                Detail = k < n ? $"integer variable {M.VarNames[k]} has no integer value in [{Model.D(M.Lb[k], double.NegativeInfinity)}, {Model.D(M.Ub[k], double.PositiveInfinity)}]"
                               : $"row {M.RowNames[k - n]} has crossed limits" };
            if (k < n && !M.IsInt[k]) R.Cert.Detail = $"variable {M.VarNames[k]} has crossed bounds";
            return;
        }
        if (status == "optimal")
        {
            R.Cert = cert.Optimal(lp.head, lp.stat);
            // refinement: if the exact check fails, tighten tolerances and continue from the same basis
            for (int attempt = 0; attempt < 3 && !R.Cert.Ok; attempt++)
            {
                lp.OptTol /= 1000; lp.FeasTol /= 1000;
                lp.Refactor();
                var st2 = lp.Solve();
                if (st2 != LpStatus.Optimal) break;
                R.Cert = cert.Optimal(lp.head, lp.stat);
                if (R.Cert.Ok) R.Cert.Detail += $" (after {attempt + 1} refinement pass{(attempt > 0 ? "es" : "")})";
                R.LpIterations = lp.Iterations;
            }
        }
        else if (status == "infeasible")
        {
            if (nodes > 0) { R.Cert = new Certificate { Ok = false, Kind = "infeasible", Detail = "infeasibility found by search (no exact certificate)" }; return; }
            var c1 = cert.InfeasiblePhase1(lp.head, lp.x, lp.lb, lp.ub, lp.FeasTol);
            if (!c1.Ok && lp.InfeasRow >= 0) c1 = cert.InfeasibleRow(lp.head, lp.InfeasRow);
            R.Cert = c1;
        }
        else if (status == "unbounded") R.Cert = cert.Unbounded(lp.head, lp.stat, lp.RayVar, lp.RayDir);
        if (status == "optimal" && R.Cert.Ok) R.Objective = R.Cert.Objective.Value.ToDouble();
    }
}
