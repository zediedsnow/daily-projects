using System;
using System.Collections.Generic;

namespace Pivot;

public enum LpStatus { Optimal, Infeasible, Unbounded, IterationLimit, Cutoff }

/// <summary>
/// Bounded-variable revised simplex.  Internal form (minimisation):
///     A x - r = 0,   l &lt;= (x, r) &lt;= u
/// with one "row variable" r_i per constraint (column -e_i), so there is no right-hand
/// side at all and every constraint type, range and free row is just a bound on r_i.
/// The basis inverse is kept explicitly (dense, product-form updates, periodic
/// re-inversion by Gauss-Jordan with partial pivoting and automatic basis repair).
/// Primal simplex: phase 1 minimises the sum of infeasibilities from any basis
/// (so it warm-starts after any change); phase 2 uses Dantzig pricing with a Harris
/// two-pass ratio test, bound flipping and a Bland fallback against cycling.
/// Dual simplex: largest-infeasibility leaving row, Harris dual ratio test; used for
/// branch-and-bound children and after adding cuts.
/// </summary>
public sealed class LpSolver
{
    public const byte Basic = 0, AtLower = 1, AtUpper = 2, IsFree = 3;

    public int n, m;                 // structurals, rows
    public int N => n + m;
    // sparse columns of A
    public List<int>[] colRow;
    public List<double>[] colVal;
    // row-wise copy (for activity computations)
    public List<(int col, double v)>[] rows;
    public double[] lb, ub, cost;    // length N
    public double[] x;               // length N
    public int[] head;               // basic variable in each basis position
    public byte[] stat;              // per variable
    double[][] binv;                 // m x m
    int sinceRefactor;
    public long Iterations;
    public int RefactorEvery = 80;

    static readonly bool Debug = Environment.GetEnvironmentVariable("PIVOT_DEBUG") != null;
    public double FeasTol = 1e-9, OptTol = 1e-9, PivTol = 1e-9;
    public double ObjScale = 1;      // costs are already sign-adjusted (min)

    // last unboundedness information (for certificates)
    public int RayVar = -1; public int RayDir;
    // last dual-simplex infeasibility row
    public int InfeasRow = -1;
    public int CrossedBound = -1;

    public LpSolver(int nStruct, List<(int col, double v)>[] rowsIn, double[] lbIn, double[] ubIn, double[] costIn)
    {
        n = nStruct; m = rowsIn.Length;
        colRow = new List<int>[n]; colVal = new List<double>[n];
        for (int j = 0; j < n; j++) { colRow[j] = new(); colVal[j] = new(); }
        rows = new List<(int, double)>[m];
        for (int i = 0; i < m; i++)
        {
            rows[i] = new List<(int, double)>(rowsIn[i]);
            foreach (var (c, v) in rowsIn[i]) { colRow[c].Add(i); colVal[c].Add(v); }
        }
        lb = (double[])lbIn.Clone(); ub = (double[])ubIn.Clone(); cost = (double[])costIn.Clone();
        x = new double[N];
        head = new int[m]; stat = new byte[N];
        for (int j = 0; j < n; j++) stat[j] = DefaultStatus(j);
        for (int i = 0; i < m; i++) { head[i] = n + i; stat[n + i] = Basic; }
        binv = null;
    }

    byte DefaultStatus(int j)
    {
        if (!double.IsNegativeInfinity(lb[j]))
        {
            if (!double.IsPositiveInfinity(ub[j]) && Math.Abs(ub[j]) < Math.Abs(lb[j])) return AtUpper;
            return AtLower;
        }
        if (!double.IsPositiveInfinity(ub[j])) return AtUpper;
        return IsFree;
    }

    /// <summary>Add a row lo &lt;= a.x &lt;= hi; its row variable enters the basis.</summary>
    public void AddRow(List<(int col, double v)> coefs, double lo, double hi)
    {
        int i = m;
        // shift row-variable indices: they live at n + i, so appending a row keeps indices stable.
        Array.Resize(ref lb, N + 1); Array.Resize(ref ub, N + 1); Array.Resize(ref cost, N + 1);
        Array.Resize(ref x, N + 1); Array.Resize(ref stat, N + 1); Array.Resize(ref head, m + 1);
        Array.Resize(ref rows, m + 1);
        rows[i] = new List<(int, double)>(coefs);
        foreach (var (c, v) in coefs) { colRow[c].Add(i); colVal[c].Add(v); }
        m++;
        lb[n + i] = lo; ub[n + i] = hi; cost[n + i] = 0;
        stat[n + i] = Basic; head[i] = n + i;
        binv = null; // force refactor
    }

    // ---------- linear algebra ----------

    /// <summary>alpha = B^-1 a_k</summary>
    void Ftran(int k, double[] alpha)
    {
        Array.Clear(alpha, 0, m);
        if (k < n)
        {
            var cr = colRow[k]; var cv = colVal[k];
            for (int t = 0; t < cr.Count; t++)
            {
                int r = cr[t]; double v = cv[t];
                for (int i = 0; i < m; i++) alpha[i] += binv[i][r] * v;
            }
        }
        else
        {
            int r = k - n;
            for (int i = 0; i < m; i++) alpha[i] = -binv[i][r];
        }
    }

    double RowDot(double[] rho, int k)
    {
        if (k >= n) return -rho[k - n];
        double s = 0;
        var cr = colRow[k]; var cv = colVal[k];
        for (int t = 0; t < cr.Count; t++) s += rho[cr[t]] * cv[t];
        return s;
    }

    public bool Refactor()
    {
        // B^-1 by Gauss-Jordan on [B | I] that exploits sparsity: row-variable (unit) columns are
        // pivoted first, and every elimination only touches the pivot row's nonzeros.
        var a = new double[m][];
        var inv = new double[m][];
        for (int i = 0; i < m; i++) { a[i] = new double[m]; inv[i] = new double[m]; inv[i][i] = 1; }
        for (int p = 0; p < m; p++)
        {
            int k = head[p];
            if (k < n) { var cr = colRow[k]; var cv = colVal[k]; for (int t = 0; t < cr.Count; t++) a[cr[t]][p] += cv[t]; }
            else a[k - n][p] = -1;
        }
        // column nonzero lists (rows) maintained lazily: we scan column c among unused rows
        var order = new int[m];
        int o = 0;
        for (int p = 0; p < m; p++) if (head[p] >= n) order[o++] = p;
        var structs = new List<int>();
        for (int p = 0; p < m; p++) if (head[p] < n) structs.Add(p);
        structs.Sort((x, y) => colRow[head[x]].Count.CompareTo(colRow[head[y]].Count));
        foreach (var p in structs) order[o++] = p;
        var rowUsed = new bool[m];
        var pivRowOfCol = new int[m];
        var bad = new List<int>();
        var nzA = new List<int>(); var nzI = new List<int>();
        var colDone = new bool[m];
        foreach (int c in order)
        {
            int best = -1; double bv = 1e-11;
            double colMax = 0;
            for (int r = 0; r < m; r++) if (!rowUsed[r]) colMax = Math.Max(colMax, Math.Abs(a[r][c]));
            if (colMax <= 1e-11) { bad.Add(c); pivRowOfCol[c] = -1; colDone[c] = true; continue; }
            // threshold partial pivoting preferring sparse rows
            int bestNz = int.MaxValue;
            for (int r = 0; r < m; r++)
            {
                if (rowUsed[r]) continue;
                double v = Math.Abs(a[r][c]);
                if (v < 0.1 * colMax || v <= bv * 0) continue;
                int nz = 0; var ar0 = a[r];
                for (int j = 0; j < m && nz < bestNz; j++) if (ar0[j] != 0 && !colDone[j]) nz++;
                if (nz < bestNz || (nz == bestNz && v > Math.Abs(a[best][c]))) { bestNz = nz; best = r; }
            }
            rowUsed[best] = true; pivRowOfCol[c] = best; colDone[c] = true;
            var ar = a[best]; var ir = inv[best];
            double ip = 1.0 / ar[c];
            nzA.Clear(); nzI.Clear();
            for (int j = 0; j < m; j++) { if (ar[j] != 0) { ar[j] *= ip; nzA.Add(j); } if (ir[j] != 0) { ir[j] *= ip; nzI.Add(j); } }
            for (int r = 0; r < m; r++)
            {
                if (r == best) continue;
                double f = a[r][c];
                if (f == 0) continue;
                var arr = a[r]; var irr = inv[r];
                foreach (int j in nzA) arr[j] -= f * ar[j];
                arr[c] = 0;
                foreach (int j in nzI) irr[j] -= f * ir[j];
            }
        }
        if (bad.Count > 0)
        {
            // basis repair: replace singular positions by row variables of uncovered rows
            var free = new List<int>();
            for (int r = 0; r < m; r++) if (!rowUsed[r]) free.Add(r);
            for (int t = 0; t < bad.Count; t++)
            {
                int pos = bad[t];
                int old = head[pos];
                stat[old] = NearestBound(old);
                int nr = free[t];
                head[pos] = n + nr;
                stat[n + nr] = Basic;
            }
            return Refactor();
        }
        binv = new double[m][];
        for (int c = 0; c < m; c++) binv[c] = inv[pivRowOfCol[c]];
        sinceRefactor = 0;
        ComputeBasics();
        return true;
    }

    /// <summary>Delete rows whose row variable is basic (non-binding); the remaining basis stays valid.</summary>
    public int DropBasicRows(Func<int, bool> eligible)
    {
        var keep = new List<int>();
        for (int i = 0; i < m; i++) if (!(eligible(i) && stat[n + i] == Basic)) keep.Add(i);
        if (keep.Count == m) return 0;
        int removed = m - keep.Count;
        var map = new int[m]; for (int i = 0; i < m; i++) map[i] = -1;
        for (int t = 0; t < keep.Count; t++) map[keep[t]] = t;
        int m2 = keep.Count, N2 = n + m2;
        var lb2 = new double[N2]; var ub2 = new double[N2]; var c2 = new double[N2]; var x2 = new double[N2]; var st2 = new byte[N2];
        Array.Copy(lb, lb2, n); Array.Copy(ub, ub2, n); Array.Copy(cost, c2, n); Array.Copy(x, x2, n); Array.Copy(stat, st2, n);
        var rows2 = new List<(int, double)>[m2];
        for (int t = 0; t < m2; t++)
        {
            int i = keep[t];
            rows2[t] = rows[i]; lb2[n + t] = lb[n + i]; ub2[n + t] = ub[n + i]; c2[n + t] = cost[n + i]; x2[n + t] = x[n + i]; st2[n + t] = stat[n + i];
        }
        var head2 = new List<int>();
        for (int p = 0; p < m; p++)
        {
            int k = head[p];
            if (k < n) head2.Add(k);
            else if (map[k - n] >= 0) head2.Add(n + map[k - n]);
        }
        for (int j = 0; j < n; j++) { colRow[j].Clear(); colVal[j].Clear(); }
        for (int t = 0; t < m2; t++) foreach (var (cc, v) in rows2[t]) { colRow[cc].Add(t); colVal[cc].Add(v); }
        rows = rows2; lb = lb2; ub = ub2; cost = c2; x = x2; stat = st2; head = head2.ToArray(); m = m2;
        binv = null;
        Refactor();
        return removed;
    }

    byte NearestBound(int k)
    {
        bool hasL = !double.IsNegativeInfinity(lb[k]), hasU = !double.IsPositiveInfinity(ub[k]);
        if (hasL && hasU) return Math.Abs(x[k] - lb[k]) <= Math.Abs(x[k] - ub[k]) ? AtLower : AtUpper;
        if (hasL) return AtLower;
        if (hasU) return AtUpper;
        return IsFree;
    }

    void SetNonbasicValues()
    {
        for (int k = 0; k < N; k++)
        {
            if (stat[k] == Basic) continue;
            // sanitize status against current bounds
            if (stat[k] == AtLower && double.IsNegativeInfinity(lb[k])) stat[k] = double.IsPositiveInfinity(ub[k]) ? IsFree : AtUpper;
            if (stat[k] == AtUpper && double.IsPositiveInfinity(ub[k])) stat[k] = double.IsNegativeInfinity(lb[k]) ? IsFree : AtLower;
            if (stat[k] == IsFree && !(double.IsNegativeInfinity(lb[k]) && double.IsPositiveInfinity(ub[k]))) stat[k] = DefaultStatus(k);
            x[k] = stat[k] switch { AtLower => lb[k], AtUpper => ub[k], _ => 0.0 };
        }
    }

    public void ComputeBasics()
    {
        SetNonbasicValues();
        var w = new double[m];
        for (int k = 0; k < N; k++)
        {
            if (stat[k] == Basic || x[k] == 0) continue;
            double v = x[k];
            if (k < n) { var cr = colRow[k]; var cv = colVal[k]; for (int t = 0; t < cr.Count; t++) w[cr[t]] -= cv[t] * v; }
            else w[k - n] += v;
        }
        for (int i = 0; i < m; i++)
        {
            double s = 0; var bi = binv[i];
            for (int j = 0; j < m; j++) s += bi[j] * w[j];
            x[head[i]] = s;
        }
    }

    void Pivot(int r, double[] alpha)
    {
        double ip = 1.0 / alpha[r];
        var br = binv[r];
        for (int j = 0; j < m; j++) br[j] *= ip;
        for (int i = 0; i < m; i++)
        {
            if (i == r) continue;
            double f = alpha[i];
            if (f == 0) continue;
            var bi = binv[i];
            for (int j = 0; j < m; j++) bi[j] -= f * br[j];
        }
        sinceRefactor++;
    }

    void Duals(double[] cB, double[] y)
    {
        Array.Clear(y, 0, m);
        for (int i = 0; i < m; i++)
        {
            double c = cB[i];
            if (c == 0) continue;
            var bi = binv[i];
            for (int j = 0; j < m; j++) y[j] += c * bi[j];
        }
    }

    public double ReducedCost(double[] y, int k, double[] c) => k < n ? c[k] - RowDot(y, k) : c[k] + y[k - n];

    double Infeas(int k)
    {
        double v = x[k];
        double tl = FeasTol * (1 + Math.Abs(lb[k])), tu = FeasTol * (1 + Math.Abs(ub[k]));
        if (v < lb[k] - tl) return lb[k] - v;
        if (v > ub[k] + tu) return v - ub[k];
        return 0;
    }

    public double Objective()
    {
        double s = 0;
        for (int k = 0; k < N; k++) if (cost[k] != 0) s += cost[k] * x[k];
        return s;
    }

    public bool PrimalFeasible()
    {
        for (int i = 0; i < m; i++) if (Infeas(head[i]) > 0) return false;
        return true;
    }

    // ---------- primal simplex ----------

    public LpStatus Primal(long maxIter = 1_000_000)
    {
        if (binv == null) Refactor();
        var alpha = new double[m]; var y = new double[m]; var cB = new double[m];
        var c1 = new double[N];
        bool bland = false; int stall = 0; double lastObj = double.PositiveInfinity;
        long it0 = Iterations;
        while (true)
        {
            if (Iterations - it0 > maxIter) return LpStatus.IterationLimit;
            if (sinceRefactor >= RefactorEvery) Refactor();
            // phase decision
            bool phase1 = false;
            double sumInf = 0;
            for (int i = 0; i < m; i++)
            {
                int k = head[i];
                double v = x[k];
                double tl = FeasTol * (1 + Math.Abs(lb[k])), tu = FeasTol * (1 + Math.Abs(ub[k]));
                if (v < lb[k] - tl) { cB[i] = -1; phase1 = true; sumInf += lb[k] - v; }
                else if (v > ub[k] + tu) { cB[i] = 1; phase1 = true; sumInf += v - ub[k]; }
                else cB[i] = 0;
            }
            double[] c = cost;
            if (!phase1) for (int i = 0; i < m; i++) cB[i] = cost[head[i]];
            else { c = c1; }
            Duals(cB, y);
            double obj = phase1 ? sumInf : Objective();
            if (Debug && Iterations % 500 == 0) Console.Error.WriteLine($"   it {Iterations} {(phase1 ? "P1 sumInf" : "P2 obj")} {obj:G12} bland={bland}");
            if (obj < lastObj - 1e-12 * (1 + Math.Abs(obj))) { lastObj = obj; stall = 0; bland = false; }
            else if (++stall > 60) bland = true;

            // pricing
            int q = -1; double best = 0; int dir = 0;
            for (int k = 0; k < N; k++)
            {
                byte s = stat[k];
                if (s == Basic) continue;
                if (lb[k] == ub[k]) continue; // fixed
                double d = ReducedCost(y, k, c);
                int dk = 0;
                if (s == AtLower) { if (d < -OptTol) dk = 1; }
                else if (s == AtUpper) { if (d > OptTol) dk = -1; }
                else { if (d < -OptTol) dk = 1; else if (d > OptTol) dk = -1; }
                if (dk == 0) continue;
                if (bland) { q = k; dir = dk; break; }
                double sc = Math.Abs(d);
                if (sc > best) { best = sc; q = k; dir = dk; }
            }
            if (q < 0)
            {
                if (phase1)
                {
                    // make sure this is not drift: refactor and recheck once
                    if (sinceRefactor > 0) { Refactor(); continue; }
                    return LpStatus.Infeasible;
                }
                if (sinceRefactor > 0) { Refactor(); if (!PrimalFeasible()) continue; }
                return LpStatus.Optimal;
            }
            Ftran(q, alpha);
            // ratio test; basic i changes at rate -dir*alpha_i per unit step
            double tmax = double.PositiveInfinity;
            // pass 1 (Harris, relaxed bounds)
            for (int i = 0; i < m; i++)
            {
                double a = alpha[i];
                if (Math.Abs(a) <= PivTol) continue;
                double rate = -dir * a;
                int k = head[i]; double v = x[k];
                double lim = Limit(k, v, rate, true);
                if (lim < tmax) tmax = lim;
            }
            double flip = ub[q] - lb[q];
            int r = -1; double tStep;
            if (bland)
            {
                // textbook ratio test with smallest-index tie break
                double tb = double.PositiveInfinity; int kb = int.MaxValue;
                for (int i = 0; i < m; i++)
                {
                    double a = alpha[i];
                    if (Math.Abs(a) <= PivTol) continue;
                    int k = head[i];
                    double lim = Limit(k, x[k], -dir * a, false);
                    if (double.IsPositiveInfinity(lim)) continue;
                    if (lim < tb - 1e-12 || (lim <= tb + 1e-12 && k < kb)) { tb = lim; r = i; kb = k; }
                }
                tStep = tb;
            }
            else
            {
                double bigA = 0; tStep = double.PositiveInfinity;
                for (int i = 0; i < m; i++)
                {
                    double a = alpha[i];
                    if (Math.Abs(a) <= PivTol) continue;
                    int k = head[i];
                    double lim = Limit(k, x[k], -dir * a, false);
                    if (double.IsPositiveInfinity(lim)) continue;
                    if (lim <= tmax && Math.Abs(a) > bigA) { bigA = Math.Abs(a); r = i; tStep = lim; }
                }
            }
            if (flip <= tStep && !double.IsPositiveInfinity(flip))
            {
                // bound flip, no basis change
                double t = flip;
                x[q] += dir * t;
                for (int i = 0; i < m; i++) if (alpha[i] != 0) x[head[i]] -= dir * t * alpha[i];
                stat[q] = dir > 0 ? AtUpper : AtLower;
                x[q] = dir > 0 ? ub[q] : lb[q];
                Iterations++;
                continue;
            }
            if (r < 0)
            {
                if (phase1) { Refactor(); continue; } // cannot be unbounded in phase 1; numerical trouble
                RayVar = q; RayDir = dir;
                return LpStatus.Unbounded;
            }
            {
                double t = Math.Max(tStep, 0);
                int leave = head[r];
                double rate = -dir * alpha[r];
                double v0 = x[leave];
                bool toLower = rate < 0
                    ? !(v0 > ub[leave] + FeasTol * (1 + Math.Abs(ub[leave])))
                    : (v0 < lb[leave] - FeasTol * (1 + Math.Abs(lb[leave])));
                x[q] += dir * t;
                for (int i = 0; i < m; i++) if (alpha[i] != 0) x[head[i]] -= dir * t * alpha[i];
                stat[leave] = toLower ? AtLower : AtUpper;
                x[leave] = toLower ? lb[leave] : ub[leave];
                head[r] = q; stat[q] = Basic;
                Pivot(r, alpha);
                Iterations++;
            }
        }
    }

    /// <summary>Step length until basic k (value v, rate dv/dt) blocks. Infeasible basics block when they become feasible.</summary>
    double Limit(int k, double v, double rate, bool relaxed)
    {
        double l = lb[k], u = ub[k];
        double tl = relaxed ? FeasTol * (1 + Math.Abs(l)) : 0, tu = relaxed ? FeasTol * (1 + Math.Abs(u)) : 0;
        double ftl = FeasTol * (1 + Math.Abs(l)), ftu = FeasTol * (1 + Math.Abs(u));
        if (rate < 0)
        {
            if (v > u + ftu) return Math.Max(0, (v - u + tu) / -rate);     // above ub, falling: stop at ub
            if (double.IsNegativeInfinity(l)) return double.PositiveInfinity;
            if (v < l - ftl) return double.PositiveInfinity;                    // below lb, falling: no block
            return Math.Max(0, (v - l + tl) / -rate);
        }
        else
        {
            if (v < l - ftl) return Math.Max(0, (l - v + tl) / rate);       // below lb, rising: stop at lb
            if (double.IsPositiveInfinity(u)) return double.PositiveInfinity;
            if (v > u + ftu) return double.PositiveInfinity;
            return Math.Max(0, (u - v + tu) / rate);
        }
    }

    // ---------- dual simplex ----------

    public bool DualFeasible(double tol)
    {
        var y = new double[m]; var cB = new double[m];
        for (int i = 0; i < m; i++) cB[i] = cost[head[i]];
        Duals(cB, y);
        for (int k = 0; k < N; k++)
        {
            byte s = stat[k];
            if (s == Basic || lb[k] == ub[k]) continue;
            double d = ReducedCost(y, k, cost);
            if (s == AtLower && d < -tol) return false;
            if (s == AtUpper && d > tol) return false;
            if (s == IsFree && Math.Abs(d) > tol) return false;
        }
        return true;
    }

    /// <summary>Dual simplex from a dual-feasible basis. Returns Optimal, Infeasible, Cutoff, IterationLimit,
    /// or Unbounded meaning "basis not dual feasible: use primal".</summary>
    public LpStatus Dual(long maxIter = 1_000_000, double cutoff = double.PositiveInfinity)
    {
        if (binv == null) Refactor();
        // pure feasibility problems are totally dual degenerate: primal phase 1 has a progress measure, the dual has none
        bool anyCost = false;
        for (int k = 0; k < N && !anyCost; k++) if (cost[k] != 0 && lb[k] != ub[k]) anyCost = true;
        if (!anyCost) return LpStatus.Unbounded;
        if (!DualFeasible(1e-7)) return LpStatus.Unbounded;
        double[] saved = null;
        var st = DualLoop(maxIter, cutoff, ref saved);
        LastDualPerturbed = saved != null;
        if (saved != null)
        {
            Array.Copy(saved, cost, saved.Length);
            if (st == LpStatus.Optimal) st = Primal(maxIter);
            else if (st == LpStatus.Cutoff && Objective() <= cutoff) st = Primal(maxIter);
        }
        return st;
    }

    double TrueObjective(double[] saved)
    {
        var c = saved ?? cost; double s = 0;
        for (int k = 0; k < N; k++) if (c[k] != 0) s += c[k] * x[k];
        return s;
    }

    readonly Random rng = new(12345);
    public bool LastDualPerturbed;

    LpStatus DualLoop(long maxIter, double cutoff, ref double[] saved)
    {
        int stall = 0; double lastObj = double.NegativeInfinity;
        var y = new double[m]; var cB = new double[m]; var rho = new double[m]; var alpha = new double[m];
        var d = new double[N]; var arow = new double[N];
        long it0 = Iterations;
        while (true)
        {
            if (Iterations - it0 > maxIter) return LpStatus.IterationLimit;
            if (sinceRefactor >= RefactorEvery) Refactor();
            // leaving row: largest infeasibility
            int r = -1; double worst = 0;
            for (int i = 0; i < m; i++)
            {
                double inf = Infeas(head[i]);
                if (inf > worst) { worst = inf; r = i; }
            }
            if (r < 0)
            {
                if (sinceRefactor > 0) { Refactor(); if (!PrimalFeasible()) continue; }
                return LpStatus.Optimal;
            }
            if (saved == null && !double.IsPositiveInfinity(cutoff) && (Iterations - it0) % 8 == 0 && Objective() > cutoff + 1e-7 * (1 + Math.Abs(cutoff))) return LpStatus.Cutoff;
            {
                double o = Objective();
                if (o > lastObj + 1e-12 * (1 + Math.Abs(o))) { lastObj = o; stall = 0; }
                else if (++stall > 3000 && saved != null) return LpStatus.IterationLimit;   // caller falls back to primal
                else if (stall > 50 && saved == null)
                {
                    // dual degeneracy: perturb costs in the dual-feasible direction
                    saved = (double[])cost.Clone();
                    for (int k = 0; k < N; k++)
                    {
                        if (stat[k] == Basic || lb[k] == ub[k]) continue;
                        double e = (1e-7 + 1e-6 * rng.NextDouble()) * (1 + Math.Abs(cost[k]));
                        if (stat[k] == AtLower) cost[k] += e; else if (stat[k] == AtUpper) cost[k] -= e;
                    }
                    lastObj = double.NegativeInfinity; stall = 0;
                }
            }
            if (Debug && Iterations % 500 == 0) Console.Error.WriteLine($"   dual it {Iterations} obj {Objective():G12} worst {worst:G4}");
            int leave = head[r];
            bool belowLb = x[leave] < lb[leave];
            for (int i = 0; i < m; i++) cB[i] = cost[head[i]];
            Duals(cB, y);
            Array.Copy(binv[r], rho, m);
            // dual ratio test (Harris)
            double tmax = double.PositiveInfinity;
            for (int k = 0; k < N; k++)
            {
                arow[k] = 0;
                byte s = stat[k];
                if (s == Basic || lb[k] == ub[k]) continue;
                double a = RowDot(rho, k);
                arow[k] = a;
                if (Math.Abs(a) <= PivTol) continue;
                if (!Eligible(s, a, belowLb)) continue;
                double dk = ReducedCost(y, k, cost);
                d[k] = dk;
                double ratio = (Math.Abs(dk) + OptTol) / Math.Abs(a);
                if (ratio < tmax) tmax = ratio;
            }
            int q = -1; double bigA = 0;
            for (int k = 0; k < N; k++)
            {
                double a = arow[k];
                if (a == 0 || Math.Abs(a) <= PivTol) continue;
                byte s = stat[k];
                if (s == Basic || lb[k] == ub[k] || !Eligible(s, a, belowLb)) continue;
                double ratio = Math.Abs(d[k]) / Math.Abs(a);
                if (ratio <= tmax && Math.Abs(a) > bigA) { bigA = Math.Abs(a); q = k; }
            }
            if (q < 0)
            {
                if (sinceRefactor > 0) { Refactor(); continue; }
                InfeasRow = r;
                return LpStatus.Infeasible;
            }
            Ftran(q, alpha);
            if (Math.Abs(alpha[r]) < 1e-11) { Refactor(); continue; }
            double target = belowLb ? lb[leave] : ub[leave];
            double dq = (x[leave] - target) / alpha[r];
            x[q] += dq;
            for (int i = 0; i < m; i++) if (alpha[i] != 0) x[head[i]] -= dq * alpha[i];
            stat[leave] = belowLb ? AtLower : AtUpper;
            x[leave] = target;
            head[r] = q; stat[q] = Basic;
            Pivot(r, alpha);
            Iterations++;
        }
    }

    // x_B[r] = ... - a * x_k; to raise x_B[r] we need x_k to move opposite to sign(a)
    static bool Eligible(byte s, double a, bool raise)
    {
        if (s == IsFree) return true;
        bool canIncrease = s == AtLower;
        // d x_B / d x_k = -a
        return raise ? (canIncrease ? a < 0 : a > 0) : (canIncrease ? a > 0 : a < 0);
    }

    /// <summary>Full solve from the current basis: dual if it is dual feasible, then primal to finish.</summary>
    public LpStatus Solve(long maxIter = 5_000_000)
    {
        for (int k = 0; k < N; k++) if (lb[k] > ub[k]) { CrossedBound = k; return LpStatus.Infeasible; }
        CrossedBound = -1;
        if (binv == null) Refactor(); else ComputeBasics();
        if (!PrimalFeasible())
        {
            var st = Dual(maxIter);
            if (st == LpStatus.Infeasible) return st;
        }
        return Primal(maxIter);
    }

    // ---------- warm-start state ----------

    public sealed class State
    {
        public int[] Head; public byte[] Stat; public double[][] Binv; public double[] X; public int Since;
    }

    public State Save(bool withFactor = true)
    {
        var s = new State { Head = (int[])head.Clone(), Stat = (byte[])stat.Clone(), X = (double[])x.Clone(), Since = sinceRefactor };
        if (withFactor && binv != null) { s.Binv = new double[m][]; for (int i = 0; i < m; i++) s.Binv[i] = (double[])binv[i].Clone(); }
        return s;
    }

    public void Restore(State s)
    {
        bool same = binv != null && s.Binv == null && SameBasis(s.Head);
        Array.Copy(s.Head, head, m); Array.Copy(s.Stat, stat, N);
        if (s.Binv != null) { binv = new double[m][]; for (int i = 0; i < m; i++) binv[i] = (double[])s.Binv[i].Clone(); sinceRefactor = s.Since; ComputeBasics(); }
        else if (same) ComputeBasics();
        else Refactor();
    }

    bool SameBasis(int[] h)
    {
        if (h.Length != m) return false;
        for (int i = 0; i < m; i++) if (h[i] != head[i]) return false;
        return true;
    }

    public double[] BinvRow(int r) => binv[r];
    public void Ftran(int k, double[] alpha, bool _) => Ftran(k, alpha);
    public double RowAlpha(double[] rho, int k) => RowDot(rho, k);
}
