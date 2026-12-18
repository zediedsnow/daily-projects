using System;
using System.Collections.Generic;
using System.Linq;

namespace Pivot;

/// <summary>Sparse Gaussian elimination over exact rationals with a Markowitz-style pivot choice.</summary>
public static class ExactLinear
{
    /// <summary>Solve M z = rhs where M is given by sparse rows (row i: col -> value). Returns null if singular.</summary>
    public static Rational[] Solve(List<Dictionary<int, Rational>> rowsIn, Rational[] rhsIn, int nCols)
    {
        int m = rowsIn.Count;
        var rows = rowsIn.Select(r => new Dictionary<int, Rational>(r)).ToList();
        var rhs = (Rational[])rhsIn.Clone();
        var colRows = new Dictionary<int, HashSet<int>>();
        for (int i = 0; i < m; i++)
            foreach (var c in rows[i].Keys) { if (!colRows.TryGetValue(c, out var s)) colRows[c] = s = new(); s.Add(i); }
        var done = new bool[m];
        var order = new List<(int row, int col)>();
        for (int step = 0; step < m; step++)
        {
            int pr = -1; int best = int.MaxValue;
            for (int i = 0; i < m; i++) if (!done[i] && rows[i].Count < best) { best = rows[i].Count; pr = i; }
            if (pr < 0 || best == 0) return null;
            int pc = -1; int bc = int.MaxValue;
            foreach (var c in rows[pr].Keys) { int cnt = colRows[c].Count; if (cnt < bc) { bc = cnt; pc = c; } }
            done[pr] = true;
            order.Add((pr, pc));
            var prow = rows[pr]; var pv = prow[pc];
            foreach (int i in colRows[pc].ToList())
            {
                if (i == pr || done[i]) continue;
                var f = rows[i][pc] / pv;
                foreach (var (c, v) in prow)
                {
                    var nv = (rows[i].TryGetValue(c, out var o) ? o : Rational.Zero) - f * v;
                    if (nv.IsZero) { if (rows[i].Remove(c)) colRows[c].Remove(i); }
                    else { if (!rows[i].ContainsKey(c)) colRows[c].Add(i); rows[i][c] = nv; }
                }
                rhs[i] = rhs[i] - f * rhs[pr];
            }
        }
        var z = new Rational[nCols];
        for (int c = 0; c < nCols; c++) z[c] = Rational.Zero;
        for (int t = order.Count - 1; t >= 0; t--)
        {
            var (r, c) = order[t];
            var s = rhs[r];
            foreach (var (cc, v) in rows[r]) if (cc != c) s -= v * z[cc];
            z[c] = s / rows[r][c];
        }
        return z;
    }
}

public sealed class Certificate
{
    public bool Ok;
    public string Kind;          // "optimal", "infeasible", "unbounded", "feasible"
    public string Detail;
    public Rational? Objective;  // in the model's own sense
    public Rational[] X;         // structural values
}

/// <summary>
/// Turns the floating-point simplex's final basis into a proof checked entirely in exact
/// rational arithmetic: primal feasibility + dual feasibility (optimality), a Farkas
/// combination of the rows (infeasibility), or a feasible point plus an improving ray (unboundedness).
/// </summary>
public sealed class Certifier
{
    readonly Model M;
    readonly int n, m;
    readonly List<(int row, Rational v)>[] cols;
    readonly Rational?[] lb, ub;
    readonly Rational[] c;

    public Certifier(Model model, Rational?[] lbOverride = null, Rational?[] ubOverride = null)
    {
        M = model; n = model.NumVars; m = model.NumRows;
        cols = new List<(int, Rational)>[n];
        for (int j = 0; j < n; j++) cols[j] = new();
        for (int i = 0; i < m; i++) foreach (var (j, v) in model.Rows[i]) cols[j].Add((i, v));
        lb = new Rational?[n + m]; ub = new Rational?[n + m]; c = new Rational[n + m];
        for (int j = 0; j < n; j++)
        {
            lb[j] = lbOverride != null ? lbOverride[j] : model.Lb[j];
            ub[j] = ubOverride != null ? ubOverride[j] : model.Ub[j];
            c[j] = model.Maximize ? -model.Cost[j] : model.Cost[j];
        }
        for (int i = 0; i < m; i++) { lb[n + i] = model.RowLo[i]; ub[n + i] = model.RowHi[i]; c[n + i] = Rational.Zero; }
    }

    IEnumerable<(int row, Rational v)> Col(int k) => k < n ? cols[k] : new[] { (k - n, -Rational.One) };

    bool NonbasicValues(byte[] stat, Rational[] xs, out string err)
    {
        err = null;
        for (int k = 0; k < n + m; k++)
        {
            if (stat[k] == LpSolver.Basic) continue;
            switch (stat[k])
            {
                case LpSolver.AtLower: if (!lb[k].HasValue) { err = "nonbasic at infinite lower bound"; return false; } xs[k] = lb[k].Value; break;
                case LpSolver.AtUpper: if (!ub[k].HasValue) { err = "nonbasic at infinite upper bound"; return false; } xs[k] = ub[k].Value; break;
                default: xs[k] = Rational.Zero; break;
            }
        }
        return true;
    }

    Rational[] SolveB(int[] head, Rational[] rhs)
    {
        // rows of B: row i, position p -> coefficient of head[p] in row i
        var rows = new List<Dictionary<int, Rational>>();
        for (int i = 0; i < m; i++) rows.Add(new());
        for (int p = 0; p < m; p++) foreach (var (i, v) in Col(head[p])) rows[i][p] = v;
        return ExactLinear.Solve(rows, rhs, m);
    }

    Rational[] SolveBt(int[] head, Rational[] rhs)
    {
        var rows = new List<Dictionary<int, Rational>>();
        for (int p = 0; p < m; p++)
        {
            var d = new Dictionary<int, Rational>();
            foreach (var (i, v) in Col(head[p])) d[i] = v;
            rows.Add(d);
        }
        return ExactLinear.Solve(rows, rhs, m);
    }

    Rational[] Primal(int[] head, byte[] stat, out string err)
    {
        var xs = new Rational[n + m];
        if (!NonbasicValues(stat, xs, out err)) return null;
        var w = new Rational[m];
        for (int i = 0; i < m; i++) w[i] = Rational.Zero;
        for (int k = 0; k < n + m; k++)
            if (stat[k] != LpSolver.Basic && !xs[k].IsZero)
                foreach (var (i, v) in Col(k)) w[i] -= v * xs[k];
        var xb = SolveB(head, w);
        if (xb == null) { err = "basis singular in exact arithmetic"; return null; }
        for (int p = 0; p < m; p++) xs[head[p]] = xb[p];
        return xs;
    }

    string BoundViolation(Rational[] xs)
    {
        for (int k = 0; k < n + m; k++)
        {
            if (lb[k].HasValue && xs[k] < lb[k].Value) return $"{Name(k)} = {xs[k].ToDouble():G6} below its lower bound";
            if (ub[k].HasValue && xs[k] > ub[k].Value) return $"{Name(k)} = {xs[k].ToDouble():G6} above its upper bound";
        }
        return null;
    }

    string Name(int k) => k < n ? M.VarNames[k] : "row " + M.RowNames[k - n];

    Rational ObjOf(Rational[] xs)
    {
        var s = Rational.Zero;
        for (int j = 0; j < n; j++) if (!M.Cost[j].IsZero) s += M.Cost[j] * xs[j];
        return s + M.ObjOffset;
    }

    /// <summary>The exact basic point of a basis, or null with a reason if it violates a bound.</summary>
    public Rational[] BasisPoint(int[] head, byte[] stat, out string err)
    {
        var xs = Primal(head, stat, out err);
        if (xs == null) return null;
        err = BoundViolation(xs);
        return err == null ? xs.Take(n).ToArray() : null;
    }

    public Certificate Optimal(int[] head, byte[] stat)
    {
        var xs = Primal(head, stat, out string err);
        if (xs == null) return new Certificate { Ok = false, Kind = "optimal", Detail = err };
        string v = BoundViolation(xs);
        if (v != null) return new Certificate { Ok = false, Kind = "optimal", Detail = "primal: " + v };
        var cB = new Rational[m];
        for (int p = 0; p < m; p++) cB[p] = c[head[p]];
        var y = SolveBt(head, cB);
        if (y == null) return new Certificate { Ok = false, Kind = "optimal", Detail = "singular transpose" };
        for (int k = 0; k < n + m; k++)
        {
            if (stat[k] == LpSolver.Basic) continue;
            if (lb[k].HasValue && ub[k].HasValue && lb[k].Value == ub[k].Value) continue;
            var d = c[k];
            foreach (var (i, a) in Col(k)) d -= y[i] * a;
            bool okd = stat[k] switch
            {
                LpSolver.AtLower => d.Sign >= 0,
                LpSolver.AtUpper => d.Sign <= 0,
                _ => d.IsZero
            };
            if (!okd) return new Certificate { Ok = false, Kind = "optimal", Detail = $"dual: reduced cost of {Name(k)} has the wrong sign ({d.ToDouble():G3})" };
        }
        return new Certificate { Ok = true, Kind = "optimal", Objective = ObjOf(xs), X = xs.Take(n).ToArray(),
            Detail = "basis is primal and dual feasible in exact arithmetic" };
    }

    /// <summary>y certifies infeasibility if 0 lies outside the range of (y^T [A -I]) z over the bound box.</summary>
    public Certificate Farkas(Rational[] y)
    {
        var g = new Rational[n + m];
        for (int k = 0; k < n + m; k++) g[k] = Rational.Zero;
        for (int j = 0; j < n; j++) foreach (var (i, a) in cols[j]) g[j] += y[i] * a;
        for (int i = 0; i < m; i++) g[n + i] = -y[i];
        Rational lo = Rational.Zero, hi = Rational.Zero; bool loInf = false, hiInf = false;
        for (int k = 0; k < n + m; k++)
        {
            if (g[k].IsZero) continue;
            if (g[k].Sign > 0)
            {
                if (lb[k].HasValue) lo += g[k] * lb[k].Value; else loInf = true;
                if (ub[k].HasValue) hi += g[k] * ub[k].Value; else hiInf = true;
            }
            else
            {
                if (ub[k].HasValue) lo += g[k] * ub[k].Value; else loInf = true;
                if (lb[k].HasValue) hi += g[k] * lb[k].Value; else hiInf = true;
            }
        }
        bool ok = (!loInf && lo.Sign > 0) || (!hiInf && hi.Sign < 0);
        int support = y.Count(v => !v.IsZero);
        return new Certificate { Ok = ok, Kind = "infeasible",
            Detail = ok ? $"Farkas combination of {support} rows: y^T(Ax - r) = 0 for every point, but over the bound box it ranges in [{(loInf ? "-inf" : lo.ToDouble().ToString("G6"))}, {(hiInf ? "inf" : hi.ToDouble().ToString("G6"))}]"
                        : "Farkas check failed" };
    }

    public Certificate InfeasiblePhase1(int[] head, double[] xFloat, double[] lbF, double[] ubF, double tol)
    {
        var cB = new Rational[m];
        for (int p = 0; p < m; p++)
        {
            int k = head[p];
            double v = xFloat[k];
            cB[p] = v < lbF[k] - tol * (1 + Math.Abs(lbF[k])) ? -Rational.One : v > ubF[k] + tol * (1 + Math.Abs(ubF[k])) ? Rational.One : Rational.Zero;
        }
        var y = SolveBt(head, cB);
        if (y == null) return new Certificate { Ok = false, Kind = "infeasible", Detail = "singular" };
        return Farkas(y);
    }

    public Certificate InfeasibleRow(int[] head, int r)
    {
        var e = new Rational[m];
        for (int p = 0; p < m; p++) e[p] = p == r ? Rational.One : Rational.Zero;
        var y = SolveBt(head, e);
        if (y == null) return new Certificate { Ok = false, Kind = "infeasible", Detail = "singular" };
        return Farkas(y);
    }

    public Certificate Unbounded(int[] head, byte[] stat, int q, int dir)
    {
        var xs = Primal(head, stat, out string err);
        if (xs == null) return new Certificate { Ok = false, Kind = "unbounded", Detail = err };
        string v = BoundViolation(xs);
        if (v != null) return new Certificate { Ok = false, Kind = "unbounded", Detail = "start point: " + v };
        var aq = new Rational[m];
        for (int i = 0; i < m; i++) aq[i] = Rational.Zero;
        foreach (var (i, a) in Col(q)) aq[i] += a;
        var alpha = SolveB(head, aq);
        var dz = new Rational[n + m];
        for (int k = 0; k < n + m; k++) dz[k] = Rational.Zero;
        dz[q] = new Rational(dir);
        for (int p = 0; p < m; p++) dz[head[p]] = -new Rational(dir) * alpha[p];
        var slope = Rational.Zero;
        for (int k = 0; k < n + m; k++)
        {
            if (dz[k].Sign > 0 && ub[k].HasValue) return new Certificate { Ok = false, Kind = "unbounded", Detail = "ray hits an upper bound" };
            if (dz[k].Sign < 0 && lb[k].HasValue) return new Certificate { Ok = false, Kind = "unbounded", Detail = "ray hits a lower bound" };
            slope += c[k] * dz[k];
        }
        if (slope.Sign >= 0) return new Certificate { Ok = false, Kind = "unbounded", Detail = "ray does not improve" };
        return new Certificate { Ok = true, Kind = "unbounded", X = xs.Take(n).ToArray(),
            Detail = $"exact feasible point plus a ray with objective slope {(M.Maximize ? -slope : slope).ToDouble():G6} per unit" };
    }

    /// <summary>Checks only the recession ray of an unbounded basis: [A -I] dz = 0, dz respects every infinite bound, c.dz &lt; 0.</summary>
    public string Ray(int[] head, int q, int dir, out string slopeText)
    {
        slopeText = "";
        var aq = new Rational[m];
        for (int i = 0; i < m; i++) aq[i] = Rational.Zero;
        foreach (var (i, a) in Col(q)) aq[i] += a;
        var alpha = SolveB(head, aq);
        if (alpha == null) return "singular basis";
        var dz = new Rational[n + m];
        for (int k = 0; k < n + m; k++) dz[k] = Rational.Zero;
        dz[q] = new Rational(dir);
        for (int p = 0; p < m; p++) dz[head[p]] = -new Rational(dir) * alpha[p];
        var slope = Rational.Zero;
        for (int k = 0; k < n + m; k++)
        {
            if (dz[k].Sign > 0 && ub[k].HasValue) return "ray hits an upper bound";
            if (dz[k].Sign < 0 && lb[k].HasValue) return "ray hits a lower bound";
            slope += c[k] * dz[k];
        }
        if (slope.Sign >= 0) return "ray does not improve";
        slopeText = (M.Maximize ? -slope : slope).ToDouble().ToString("G6");
        return null;
    }

    /// <summary>Exact feasibility check of a full structural point against the original rows and bounds.</summary>
    public string CheckPoint(Rational[] xs, bool checkIntegrality)
    {
        for (int j = 0; j < n; j++)
        {
            if (lb[j].HasValue && xs[j] < lb[j].Value) return $"{M.VarNames[j]} below lower bound";
            if (ub[j].HasValue && xs[j] > ub[j].Value) return $"{M.VarNames[j]} above upper bound";
            if (checkIntegrality && M.IsInt[j] && !xs[j].IsInteger) return $"{M.VarNames[j]} not integral";
        }
        for (int i = 0; i < m; i++)
        {
            var s = Rational.Zero;
            foreach (var (j, a) in M.Rows[i]) s += a * xs[j];
            if (M.RowLo[i].HasValue && s < M.RowLo[i].Value) return $"row {M.RowNames[i]} below its lower limit";
            if (M.RowHi[i].HasValue && s > M.RowHi[i].Value) return $"row {M.RowNames[i]} above its upper limit";
        }
        return null;
    }

    public Rational Objective(Rational[] xs) => ObjOf(xs);
}
