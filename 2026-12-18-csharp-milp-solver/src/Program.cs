using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;

namespace Pivot;

public static class Program
{
    static string Usage = @"pivot - an LP/MILP solver with exact certificates

usage:
  pivot <model.lp|model.mps> [options]      solve and print a report
  pivot batch <files or dirs...> [options]  one JSON line per model (for differential testing)
  pivot sudoku <81 digits, 0 or . = blank>  solve a sudoku as a 729-binary MIP
  pivot convert <model.mps> <out.lp>        write a model in LP format

options:
  --no-cuts --no-heuristics --no-strong --no-cert   disable a component
  --time <seconds>   time limit (default 600)
  --nodes <n>        node limit
  --quiet            no progress log
  --solution         print nonzero variable values
  --json             machine-readable result";

    public static int Main(string[] args)
    {
        CultureInfo.DefaultThreadCurrentCulture = CultureInfo.InvariantCulture;
        CultureInfo.CurrentCulture = CultureInfo.InvariantCulture;
        if (args.Length == 0) { Console.WriteLine(Usage); return 1; }
        var opt = new Options();
        bool json = false, sol = false;
        var pos = new List<string>();
        for (int i = 0; i < args.Length; i++)
        {
            switch (args[i])
            {
                case "--no-cuts": opt.Cuts = false; break;
                case "--no-heuristics": opt.Heuristics = false; break;
                case "--no-strong": opt.StrongBranching = false; break;
                case "--no-cert": opt.Certify = false; break;
                case "--time": opt.TimeLimit = double.Parse(args[++i]); break;
                case "--nodes": opt.NodeLimit = long.Parse(args[++i]); break;
                case "--quiet": opt.Verbose = false; break;
                case "--json": json = true; break;
                case "--solution": sol = true; break;
                case "-h": case "--help": Console.WriteLine(Usage); return 0;
                default: pos.Add(args[i]); break;
            }
        }
        if (pos.Count == 0) { Console.WriteLine(Usage); return 1; }
        switch (pos[0])
        {
            case "batch":
                opt.Verbose = false;
                foreach (var f in pos.Skip(1).SelectMany<string, string>(p => Directory.Exists(p) ? Directory.GetFiles(p).Where(x => x.EndsWith(".mps") || x.EndsWith(".lp")).OrderBy(x => x, StringComparer.Ordinal).ToArray() : new[] { p }))
                {
                    try { var mdl = Model.Load(f); var r = new MipSolver(mdl, opt).Solve(); Console.WriteLine(Json(mdl, r, true)); }
                    catch (Exception e) { Console.WriteLine($"{{\"name\":\"{Path.GetFileNameWithoutExtension(f)}\",\"status\":\"error\",\"error\":{Q(e.Message)}}}"); }
                    Console.Out.Flush();
                }
                return 0;
            case "sudoku":
                return Sudoku.Run(pos.Count > 1 ? pos[1] : null, opt);
            case "convert":
                File.WriteAllText(pos[2], Model.Load(pos[1]).WriteLp());
                return 0;
        }
        var model = Model.Load(pos[0]);
        if (!json && opt.Verbose)
            Console.Error.WriteLine($"{model.Name}: {model.NumRows} rows, {model.NumVars} columns ({model.IsInt.Count(b => b)} integer), {model.Rows.Sum(r => r.Count)} nonzeros");
        var res = new MipSolver(model, opt).Solve();
        if (json) { Console.WriteLine(Json(model, res, sol)); return 0; }
        Report(model, res, sol);
        return 0;
    }

    static void Report(Model model, Result r, bool sol)
    {
        Console.WriteLine($"status        {r.Status}");
        if (!double.IsNaN(r.Objective)) Console.WriteLine($"objective     {r.Objective.ToString("R")}");
        bool mip = model.IsInt.Any(b => b);
        if (mip && !double.IsNaN(r.BestBound)) Console.WriteLine($"best bound    {r.BestBound.ToString("R")}");
        if (mip)
        {
            Console.WriteLine($"root bound    {r.RootBound:G12} -> {r.RootBoundAfterCuts:G12} after {r.Cuts} Gomory cuts in {r.CutRounds} rounds");
            Console.WriteLine($"nodes         {r.Nodes}");
            if (r.IncumbentFrom != null) Console.WriteLine($"incumbent by  {r.IncumbentFrom}");
        }
        Console.WriteLine($"simplex iters {r.LpIterations}");
        Console.WriteLine($"time          {r.Seconds:F3} s");
        if (r.Cert != null)
        {
            Console.WriteLine($"certificate   {(r.Cert.Ok ? "VERIFIED" : "FAILED")} ({r.Cert.Kind}): {r.Cert.Detail}");
            if (r.Cert.Ok && r.Cert.Objective.HasValue)
            {
                var q = r.Cert.Objective.Value;
                string s = q.ToString();
                if (s.Length > 90) s = s.Substring(0, 40) + $"...({s.Length} chars)..." + s.Substring(s.Length - 40);
                Console.WriteLine($"exact value   {s}");
            }
        }
        if (sol && r.X != null)
        {
            Console.WriteLine("solution (nonzeros):");
            for (int j = 0; j < model.NumVars; j++)
            {
                if (r.Cert?.X != null && r.Cert.Ok) { if (!r.Cert.X[j].IsZero) Console.WriteLine($"  {model.VarNames[j],-16} {r.Cert.X[j]}"); }
                else if (Math.Abs(r.X[j]) > 1e-9) Console.WriteLine($"  {model.VarNames[j],-16} {r.X[j]:G12}");
            }
        }
    }

    static string Q(string s) => "\"" + s.Replace("\\", "\\\\").Replace("\"", "\\\"") + "\"";
    static string D(double d) => double.IsNaN(d) || double.IsInfinity(d) ? "null" : d.ToString("R");

    public static string Json(Model model, Result r, bool withX)
    {
        var sb = new StringBuilder();
        sb.Append($"{{\"name\":{Q(model.Name)},\"status\":{Q(r.Status)},\"objective\":{D(r.Objective)},\"bound\":{D(r.BestBound)}");
        sb.Append($",\"nodes\":{r.Nodes},\"iterations\":{r.LpIterations},\"cuts\":{r.Cuts},\"seconds\":{r.Seconds.ToString("F4")}");
        sb.Append($",\"root_bound\":{D(r.RootBound)},\"root_bound_cuts\":{D(r.RootBoundAfterCuts)}");
        if (r.Cert != null)
        {
            sb.Append($",\"cert_ok\":{(r.Cert.Ok ? "true" : "false")},\"cert_kind\":{Q(r.Cert.Kind)},\"cert_detail\":{Q(r.Cert.Detail ?? "")}");
            if (r.Cert.Objective.HasValue) sb.Append($",\"exact_objective\":{Q(r.Cert.Objective.Value.ToString())}");
        }
        if (withX && r.X != null) sb.Append(",\"x\":[" + string.Join(",", r.X.Select(D)) + "]");
        sb.Append('}');
        return sb.ToString();
    }
}

/// <summary>Sudoku as an exact-cover MIP: x[r,c,d] binary, 324 equality rows.</summary>
public static class Sudoku
{
    public static Model Build(string grid)
    {
        var m = new Model { Name = "sudoku" };
        int V(int r, int c, int d) => (r * 9 + c) * 9 + d;
        for (int r = 0; r < 9; r++) for (int c = 0; c < 9; c++) for (int d = 0; d < 9; d++)
        {
            char ch = grid[r * 9 + c];
            bool given = ch >= '1' && ch <= '9';
            var lb = given && ch - '1' == d ? Rational.One : Rational.Zero;
            var ub = given && ch - '1' != d ? Rational.Zero : Rational.One;
            m.AddVar($"x{r + 1}{c + 1}{d + 1}", lb, ub, Rational.Zero, true);
        }
        var one = Rational.One;
        for (int r = 0; r < 9; r++) for (int c = 0; c < 9; c++)
            m.AddRow($"cell{r + 1}{c + 1}", Enumerable.Range(0, 9).Select(d => (V(r, c, d), one)).ToList(), one, one);
        for (int d = 0; d < 9; d++)
        {
            for (int r = 0; r < 9; r++) m.AddRow($"row{r + 1}_{d + 1}", Enumerable.Range(0, 9).Select(c => (V(r, c, d), one)).ToList(), one, one);
            for (int c = 0; c < 9; c++) m.AddRow($"col{c + 1}_{d + 1}", Enumerable.Range(0, 9).Select(r => (V(r, c, d), one)).ToList(), one, one);
            for (int b = 0; b < 9; b++)
                m.AddRow($"box{b + 1}_{d + 1}", Enumerable.Range(0, 9).Select(k => (V(b / 3 * 3 + k / 3, b % 3 * 3 + k % 3, d), one)).ToList(), one, one);
        }
        return m;
    }

    public static int Run(string grid, Options opt)
    {
        // "Platinum Blonde"-style hard default puzzle
        grid ??= "000000012000000003002300400001800005060070800000009000008500000900040500470006000";
        grid = new string(grid.Where(ch => char.IsDigit(ch) || ch == '.').Select(ch => ch == '.' ? '0' : ch).ToArray());
        if (grid.Length != 81) { Console.Error.WriteLine("need 81 cells"); return 1; }
        var model = Build(grid);
        var res = new MipSolver(model, opt).Solve();
        Console.WriteLine($"status {res.Status}, {res.Nodes} nodes, {res.LpIterations} simplex iterations, {res.Seconds:F2} s");
        if (res.X == null) return 2;
        var sb = new StringBuilder();
        for (int r = 0; r < 9; r++)
        {
            if (r % 3 == 0) sb.AppendLine("+-------+-------+-------+");
            for (int c = 0; c < 9; c++)
            {
                if (c % 3 == 0) sb.Append("| ");
                int d = Enumerable.Range(0, 9).First(dd => res.X[(r * 9 + c) * 9 + dd] > 0.5);
                sb.Append(d + 1).Append(' ');
            }
            sb.AppendLine("|");
        }
        sb.AppendLine("+-------+-------+-------+");
        Console.Write(sb);
        if (res.Cert != null) Console.WriteLine($"certificate {(res.Cert.Ok ? "VERIFIED" : "FAILED")}: {res.Cert.Detail}");
        return 0;
    }
}
