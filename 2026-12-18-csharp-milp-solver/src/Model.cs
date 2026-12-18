using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;

namespace Pivot;

/// <summary>
/// A mixed-integer linear program kept twice: as doubles for the simplex and as
/// exact rationals (parsed straight from the decimal text) for certification.
/// minimize/maximize c.x + offset  s.t.  lo_i &lt;= a_i.x &lt;= hi_i,  l &lt;= x &lt;= u,  x_j integer for j in I.
/// Exact bounds use null for infinity.
/// </summary>
public sealed class Model
{
    public string Name = "model";
    public bool Maximize;
    public Rational ObjOffset = Rational.Zero;

    public readonly List<string> VarNames = new();
    public readonly List<Rational?> Lb = new(), Ub = new();
    public readonly List<Rational> Cost = new();
    public readonly List<bool> IsInt = new();

    public readonly List<string> RowNames = new();
    public readonly List<List<(int col, Rational val)>> Rows = new();
    public readonly List<Rational?> RowLo = new(), RowHi = new();

    readonly Dictionary<string, int> varIndex = new();
    readonly Dictionary<string, int> rowIndex = new();

    public int NumVars => VarNames.Count;
    public int NumRows => RowNames.Count;

    public int AddVar(string name, Rational? lb, Rational? ub, Rational cost, bool isInt)
    {
        int k = VarNames.Count;
        VarNames.Add(name); Lb.Add(lb); Ub.Add(ub); Cost.Add(cost); IsInt.Add(isInt);
        varIndex[name] = k;
        return k;
    }

    public int GetOrAddVar(string name)
    {
        if (varIndex.TryGetValue(name, out int k)) return k;
        return AddVar(name, Rational.Zero, null, Rational.Zero, false);
    }

    public bool TryVar(string name, out int k) => varIndex.TryGetValue(name, out k);
    public bool TryRow(string name, out int i) => rowIndex.TryGetValue(name, out i);

    public int AddRow(string name, List<(int, Rational)> coefs, Rational? lo, Rational? hi)
    {
        int i = RowNames.Count;
        name ??= "R" + i;
        RowNames.Add(name); Rows.Add(coefs); RowLo.Add(lo); RowHi.Add(hi);
        rowIndex[name] = i;
        return i;
    }

    public static double D(Rational? r, double inf) => r.HasValue ? r.Value.ToDouble() : inf;

    public static Model Load(string path)
    {
        string text = File.ReadAllText(path);
        string ext = Path.GetExtension(path).ToLowerInvariant();
        var m = ext == ".lp" ? LpFormat.Parse(text) : Mps.Parse(text);
        if (m.Name == "model") m.Name = Path.GetFileNameWithoutExtension(path);
        return m;
    }

    /// <summary>Merge duplicate entries and drop zeros in every row.</summary>
    public void Normalize()
    {
        for (int i = 0; i < Rows.Count; i++)
        {
            var acc = new SortedDictionary<int, Rational>();
            foreach (var (c, v) in Rows[i]) acc[c] = acc.TryGetValue(c, out var o) ? o + v : v;
            Rows[i] = acc.Where(kv => !kv.Value.IsZero).Select(kv => (kv.Key, kv.Value)).ToList();
        }
    }

    public string WriteLp()
    {
        var sb = new StringBuilder();
        var VarNames = SafeNames(this.VarNames, "x_");
        var RowNames = SafeNames(this.RowNames, "c_");
        string Term(Rational v, int j, bool first)
        {
            string s = v.Sign < 0 ? "- " : (first ? "" : "+ ");
            var a = v.Sign < 0 ? -v : v;
            return s + (a == Rational.One ? "" : Fmt(a) + " ") + VarNames[j];
        }
        sb.AppendLine(Maximize ? "Maximize" : "Minimize");
        sb.Append(" obj:");
        bool f = true;
        for (int j = 0; j < NumVars; j++) if (!Cost[j].IsZero) { sb.Append(' ').Append(Term(Cost[j], j, f)); f = false; }
        if (f) sb.Append(" 0 " + (NumVars > 0 ? VarNames[0] : ""));
        if (!ObjOffset.IsZero) sb.Append(ObjOffset.Sign < 0 ? " - " : " + ").Append(Fmt(ObjOffset.Sign < 0 ? -ObjOffset : ObjOffset));
        sb.AppendLine().AppendLine("Subject To");
        for (int i = 0; i < NumRows; i++)
        {
            var sbr = new StringBuilder();
            bool first = true;
            foreach (var (c, v) in Rows[i]) { sbr.Append(' ').Append(Term(v, c, first)); first = false; }
            if (first) continue;
            if (RowLo[i].HasValue && RowHi[i].HasValue && RowLo[i].Value == RowHi[i].Value)
                sb.AppendLine($" {RowNames[i]}:{sbr} = {Fmt(RowLo[i].Value)}");
            else
            {
                if (RowLo[i].HasValue && RowHi[i].HasValue)
                {
                    // ranged row: two plain inequalities (portable across LP-format readers)
                    sb.AppendLine($" {RowNames[i]}_lo:{sbr} >= {Fmt(RowLo[i].Value)}");
                    sb.AppendLine($" {RowNames[i]}_hi:{sbr} <= {Fmt(RowHi[i].Value)}");
                }
                else if (RowLo[i].HasValue) sb.AppendLine($" {RowNames[i]}:{sbr} >= {Fmt(RowLo[i].Value)}");
                else if (RowHi[i].HasValue) sb.AppendLine($" {RowNames[i]}:{sbr} <= {Fmt(RowHi[i].Value)}");
            }
        }
        sb.AppendLine("Bounds");
        for (int j = 0; j < NumVars; j++)
        {
            var lb = Lb[j]; var ub = Ub[j];
            if (!lb.HasValue && !ub.HasValue) sb.AppendLine($" {VarNames[j]} free");
            else if (lb.HasValue && ub.HasValue && lb.Value == ub.Value) sb.AppendLine($" {VarNames[j]} = {Fmt(lb.Value)}");
            else
            {
                string l = lb.HasValue ? Fmt(lb.Value) : "-inf";
                if (ub.HasValue) sb.AppendLine($" {l} <= {VarNames[j]} <= {Fmt(ub.Value)}");
                else if (!(lb.HasValue && lb.Value.IsZero)) sb.AppendLine($" {VarNames[j]} >= {l}");
            }
        }
        var ints = Enumerable.Range(0, NumVars).Where(j => IsInt[j]).ToList();
        if (ints.Count > 0)
        {
            sb.AppendLine("General");
            for (int k = 0; k < ints.Count; k += 10) sb.AppendLine(" " + string.Join(" ", ints.Skip(k).Take(10).Select(j => VarNames[j])));
        }
        sb.AppendLine("End");
        return sb.ToString();
    }

    public static string Fmt(Rational r) => r.ToExactDecimal() ?? r.ToDouble().ToString("R", CultureInfo.InvariantCulture);

    /// <summary>LP-format-safe names: legal characters only, never starting with a digit or '.', unique.</summary>
    static string[] SafeNames(List<string> names, string prefix)
    {
        var used = new HashSet<string>();
        var res = new string[names.Count];
        for (int i = 0; i < names.Count; i++)
        {
            var sb = new StringBuilder();
            foreach (char ch in names[i]) sb.Append(char.IsLetterOrDigit(ch) || "_!\"#$%&()/,;?@'{}|~".IndexOf(ch) >= 0 ? ch : '_');
            string s = sb.ToString();
            if (s.Length == 0 || char.IsDigit(s[0]) || s[0] == '.' || s[0] == 'e' || s[0] == 'E') s = prefix + s;
            if (s.ToLowerInvariant() is "inf" or "infinity" or "free" or "st" or "end" or "bounds" or "general" or "binary") s = prefix + s;
            string b = s; int k = 1;
            while (!used.Add(s)) s = b + "_" + (k++);
            res[i] = s;
        }
        return res;
    }
}

/// <summary>Free/fixed MPS reader (whitespace tokenised) with RANGES, OBJSENSE, MARKER blocks and all bound types.</summary>
public static class Mps
{
    public static Model Parse(string text)
    {
        try { return Parse(text, false); }
        catch (Exception) { return Parse(text, true); }
    }

    static string Field(string line, int from, int to)
    {
        from--; if (from >= line.Length) return "";
        return line.Substring(from, Math.Min(to, line.Length) - from).Trim();
    }

    /// <summary>Fixed-column MPS fields (names may contain spaces).</summary>
    static string[] FixedTokens(string line, string section)
    {
        string f1 = Field(line, 2, 3), f2 = Field(line, 5, 12), f3 = Field(line, 15, 22), f4 = Field(line, 25, 36), f5 = Field(line, 40, 47), f6 = Field(line, 50, 61);
        var l = new List<string>();
        switch (section)
        {
            case "ROWS": return new[] { f1, f2 };
            case "COLUMNS":
                if (f3.Trim('\'').ToUpperInvariant() == "MARKER") return new[] { f2, f3, f5 };
                l.AddRange(new[] { f2, f3, f4 }); if (f5.Length > 0) { l.Add(f5); l.Add(f6); } return l.ToArray();
            case "RHS": case "RANGES":
                l.AddRange(new[] { f2.Length > 0 ? f2 : "SET", f3, f4 }); if (f5.Length > 0) { l.Add(f5); l.Add(f6); } return l.ToArray();
            case "BOUNDS":
                return f4.Length > 0 ? new[] { f1, f2.Length > 0 ? f2 : "BND", f3, f4 } : new[] { f1, f2.Length > 0 ? f2 : "BND", f3 };
        }
        return line.Split((char[])null, StringSplitOptions.RemoveEmptyEntries);
    }

    static Model Parse(string text, bool fixedFormat)
    {
        var m = new Model();
        string section = "";
        string objRow = null;
        var rowType = new Dictionary<string, char>();
        var rowRhs = new Dictionary<string, Rational>();
        var rowRange = new Dictionary<string, Rational>();
        var cols = new Dictionary<int, List<(string row, Rational v)>>();
        bool intMarker = false;
        var boundSeen = new HashSet<int>();
        var rowOrder = new List<string>();
        var colEntries = new List<(int col, string row, Rational v)>();

        foreach (var raw in text.Split('\n'))
        {
            var line = raw.TrimEnd('\r');
            if (line.Length == 0 || line[0] == '*') continue;
            var tok = line.Split((char[])null, StringSplitOptions.RemoveEmptyEntries);
            if (tok.Length == 0) continue;
            if (fixedFormat && char.IsWhiteSpace(line[0])) tok = FixedTokens(line, section);
            if (!char.IsWhiteSpace(line[0]))
            {
                section = tok[0].ToUpperInvariant();
                if (section == "NAME" && tok.Length > 1) m.Name = tok[1];
                if (section == "OBJSENSE" && tok.Length > 1) m.Maximize = tok[1].ToUpperInvariant().StartsWith("MAX");
                if (section == "ENDATA") break;
                continue;
            }
            switch (section)
            {
                case "OBJSENSE":
                    m.Maximize = tok[0].ToUpperInvariant().StartsWith("MAX"); break;
                case "ROWS":
                {
                    char t = char.ToUpperInvariant(tok[0][0]);
                    if (t == 'N') { if (objRow == null) objRow = tok[1]; else rowType[tok[1]] = 'X'; }
                    else { rowType[tok[1]] = t; rowOrder.Add(tok[1]); }
                    break;
                }
                case "COLUMNS":
                {
                    if (tok.Length >= 3 && tok[1].Trim('\'').ToUpperInvariant() == "MARKER")
                    {
                        string mk = tok[2].Trim('\'').ToUpperInvariant();
                        if (mk == "INTORG") intMarker = true; else if (mk == "INTEND") intMarker = false;
                        continue;
                    }
                    bool existed = m.TryVar(tok[0], out int j);
                    if (!existed) j = m.AddVar(tok[0], Rational.Zero, null, Rational.Zero, intMarker);
                    for (int p = 1; p + 1 < tok.Length; p += 2)
                    {
                        var v = Rational.Parse(tok[p + 1]);
                        if (tok[p] == objRow) m.Cost[j] = m.Cost[j] + v;
                        else if (rowType.TryGetValue(tok[p], out char rt) && rt != 'X') colEntries.Add((j, tok[p], v));
                    }
                    break;
                }
                case "RHS":
                {
                    int p = tok.Length % 2 == 1 ? 1 : 0; // optional set name
                    for (; p + 1 < tok.Length; p += 2)
                    {
                        var v = Rational.Parse(tok[p + 1]);
                        if (tok[p] == objRow) m.ObjOffset = -v; else rowRhs[tok[p]] = v;
                    }
                    break;
                }
                case "RANGES":
                {
                    int p = tok.Length % 2 == 1 ? 1 : 0;
                    for (; p + 1 < tok.Length; p += 2) rowRange[tok[p]] = Rational.Parse(tok[p + 1]);
                    break;
                }
                case "BOUNDS":
                {
                    string bt = tok[0].ToUpperInvariant();
                    bool noValue = bt is "FR" or "MI" or "PL" or "BV";
                    string colName; string valS = null;
                    if (noValue) colName = tok.Length >= 3 ? tok[2] : tok[1];
                    else if (tok.Length >= 4) { colName = tok[2]; valS = tok[3]; }
                    else { colName = tok[1]; valS = tok[2]; }
                    if (!m.TryVar(colName, out int j)) continue;
                    Rational v = valS != null ? Rational.Parse(valS) : Rational.Zero;
                    boundSeen.Add(j);
                    switch (bt)
                    {
                        case "UP":
                            m.Ub[j] = v;
                            if (v.Sign < 0 && m.Lb[j].HasValue && m.Lb[j].Value.IsZero) m.Lb[j] = null;
                            break;
                        case "LO": m.Lb[j] = v; break;
                        case "FX": m.Lb[j] = v; m.Ub[j] = v; break;
                        case "FR": m.Lb[j] = null; m.Ub[j] = null; break;
                        case "MI": m.Lb[j] = null; break;
                        case "PL": m.Ub[j] = null; break;
                        case "BV": m.Lb[j] = Rational.Zero; m.Ub[j] = Rational.One; m.IsInt[j] = true; break;
                        case "LI": m.Lb[j] = v; m.IsInt[j] = true; break;
                        case "UI":
                            m.Ub[j] = v; m.IsInt[j] = true;
                            if (v.Sign < 0 && m.Lb[j].HasValue && m.Lb[j].Value.IsZero) m.Lb[j] = null;
                            break;
                    }
                    break;
                }
            }
        }
        var rowIdx = new Dictionary<string, int>();
        foreach (var r in rowOrder)
        {
            char t = rowType[r];
            if (!rowRhs.TryGetValue(r, out var b)) b = Rational.Zero;
            Rational? lo = null, hi = null;
            if (t == 'E') { lo = b; hi = b; }
            else if (t == 'L') hi = b;
            else if (t == 'G') lo = b;
            if (rowRange.TryGetValue(r, out var R))
            {
                var aR = R.Sign < 0 ? -R : R;
                if (t == 'L') lo = b - aR;
                else if (t == 'G') hi = b + aR;
                else if (t == 'E') { if (R.Sign >= 0) hi = b + aR; else lo = b - aR; }
            }
            rowIdx[r] = m.AddRow(r, new List<(int, Rational)>(), lo, hi);
        }
        foreach (var (j, r, v) in colEntries) m.Rows[rowIdx[r]].Add((j, v));
        m.Normalize();
        return m;
    }
}

/// <summary>Reader for the CPLEX LP text format (objective, constraints incl. ranges, bounds, general/binary sections).</summary>
public static class LpFormat
{
    enum T { Num, Id, Op, Colon, End }
    record struct Tok(T Kind, string S);

    static List<Tok> Lex(string line)
    {
        var res = new List<Tok>();
        int i = 0;
        while (i < line.Length)
        {
            char c = line[i];
            if (char.IsWhiteSpace(c)) { i++; continue; }
            if (c == '\\') break;
            if (c == ':') { res.Add(new(T.Colon, ":")); i++; continue; }
            if (c is '<' or '>' or '=')
            {
                int s = i++;
                while (i < line.Length && line[i] is '<' or '>' or '=') i++;
                string op = line.Substring(s, i - s);
                op = op switch { "<" or "<=" or "=<" => "<=", ">" or ">=" or "=>" => ">=", _ => "=" };
                res.Add(new(T.Op, op)); continue;
            }
            if (c is '+' or '-') { res.Add(new(T.Op, c.ToString())); i++; continue; }
            if (char.IsDigit(c) || (c == '.' && i + 1 < line.Length && char.IsDigit(line[i + 1])))
            {
                int s = i;
                while (i < line.Length && (char.IsDigit(line[i]) || line[i] == '.')) i++;
                if (i < line.Length && (line[i] == 'e' || line[i] == 'E'))
                {
                    int save = i; i++;
                    if (i < line.Length && (line[i] == '+' || line[i] == '-')) i++;
                    if (i < line.Length && char.IsDigit(line[i])) { while (i < line.Length && char.IsDigit(line[i])) i++; }
                    else i = save;
                }
                res.Add(new(T.Num, line.Substring(s, i - s))); continue;
            }
            {
                int s = i;
                while (i < line.Length && !char.IsWhiteSpace(line[i]) && line[i] is not (':' or '<' or '>' or '=' or '+' or '-' or '\\')) i++;
                if (i == s) { i++; continue; }
                res.Add(new(T.Id, line.Substring(s, i - s)));
            }
        }
        return res;
    }

    static bool IsInf(string s) { var l = s.ToLowerInvariant(); return l is "inf" or "infinity"; }

    public static Model Parse(string text)
    {
        var m = new Model();
        // join logical statements: sections switch on keywords at line starts
        string section = "";
        var pending = new List<Tok>();
        var objTerms = new List<Tok>();
        var stmts = new List<(string sec, List<Tok> toks)>();
        string[] lines = text.Split('\n');
        foreach (var raw in lines)
        {
            string line = raw.TrimEnd('\r');
            string low = line.Trim().ToLowerInvariant();
            string kw = low.Split((char[])null, StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() ?? "";
            string next = null;
            if (kw is "maximize" or "maximise" or "maximum" or "max") next = "max";
            else if (kw is "minimize" or "minimise" or "minimum" or "min") next = "min";
            else if (low.StartsWith("subject to") || low.StartsWith("such that") || kw is "st" or "s.t." or "st.") next = "st";
            else if (kw is "bounds" or "bound") next = "bounds";
            else if (kw is "general" or "generals" or "gen" or "integer" or "integers") next = "gen";
            else if (kw is "binary" or "binaries" or "bin") next = "bin";
            else if (kw == "end") next = "end";
            if (next != null)
            {
                if (pending.Count > 0) { stmts.Add((section, pending)); pending = new(); }
                section = next;
                if (next == "end") break;
                // the rest of the line after the keyword belongs to the section
                string rest = line.Trim();
                rest = next == "st" && low.StartsWith("subject to") ? rest.Substring(10) :
                       next == "st" && low.StartsWith("such that") ? rest.Substring(9) : rest.Substring(kw.Length);
                line = rest;
            }
            var toks = Lex(line);
            if (section is "st" or "bounds")
            {
                // a statement ends after "op number" (or "free"); split greedily
                foreach (var t in toks)
                {
                    pending.Add(t);
                    if (Complete(section, pending)) { stmts.Add((section, pending)); pending = new(); }
                }
            }
            else if (section is "gen" or "bin")
            {
                foreach (var t in toks) if (t.Kind == T.Id) stmts.Add((section, new List<Tok> { t }));
            }
            else if (section is "max" or "min")
            {
                m.Maximize = section == "max";
                objTerms.AddRange(toks);
            }
        }
        if (pending.Count > 0) stmts.Add((section, pending));

        // objective
        {
            var t = objTerms;
            int p = 0;
            if (t.Count >= 2 && t[0].Kind == T.Id && t[1].Kind == T.Colon) p = 2;
            var objLin = Linear(m, t, ref p, out var cst);
            foreach (var (j, v) in objLin) m.Cost[j] = m.Cost[j] + v;
            m.ObjOffset = cst;
        }
        foreach (var (sec, t) in stmts)
        {
            if (sec == "st")
            {
                int p = 0; string name = null;
                if (t.Count >= 2 && t[0].Kind == T.Id && t[1].Kind == T.Colon) { name = t[0].S; p = 2; }
                // forms: expr op num | num op expr op num
                Rational? lo = null, hi = null;
                if (p < t.Count && (t[p].Kind == T.Num || (t[p].Kind == T.Op && t[p].S is "+" or "-" && p + 1 < t.Count && t[p + 1].Kind == T.Num && p + 2 < t.Count && t[p + 2].Kind == T.Op && t[p + 2].S is "<=" or ">=" or "=")))
                {
                    int q = p; var left = Number(t, ref q);
                    if (q < t.Count && t[q].Kind == T.Op && t[q].S is "<=" or ">=")
                    {
                        if (t[q].S == "<=") lo = left; else hi = left;
                        p = q + 1;
                    }
                }
                var terms = Linear(m, t, ref p, out var cst);
                if (p >= t.Count || t[p].Kind != T.Op) throw new FormatException("constraint without operator: " + string.Join(" ", t.Select(x => x.S)));
                string op = t[p++].S;
                var rhs = Number(t, ref p) - cst;
                if (lo.HasValue) lo = lo.Value - cst;
                if (hi.HasValue) hi = hi.Value - cst;
                if (op == "<=") hi = rhs; else if (op == ">=") lo = rhs; else { lo = rhs; hi = rhs; }
                m.AddRow(name, terms, lo, hi);
            }
            else if (sec == "bounds")
            {
                ApplyBound(m, t);
            }
            else if (sec == "gen" || sec == "bin")
            {
                int j = m.GetOrAddVar(t[0].S);
                m.IsInt[j] = true;
                if (sec == "bin") { m.Lb[j] = Rational.Zero; m.Ub[j] = Rational.One; }
            }
        }
        m.Normalize();
        return m;
    }

    static bool Complete(string sec, List<Tok> p)
    {
        if (sec == "bounds" && p.Count >= 2 && p[^1].Kind == T.Id && p[^1].S.ToLowerInvariant() == "free") return true;
        // need: ... op [sign] (num|inf) and not followed by another op (lookahead handled by caller: ranges "a <= x <= b")
        int ops = p.Count(t => t.Kind == T.Op && t.S is "<=" or ">=" or "=");
        if (ops == 0) return false;
        var last = p[^1];
        bool endsWithValue = last.Kind == T.Num || (last.Kind == T.Id && IsInf(last.S));
        if (!endsWithValue) return false;
        // last relational operator must have something on its left that is not just a number (else range start)
        int lastOp = p.FindLastIndex(t => t.Kind == T.Op && t.S is "<=" or ">=" or "=");
        bool leftIsOnlyNumber = true;
        for (int i = 0; i < lastOp; i++)
        {
            if (i == 1 && p[1].Kind == T.Colon) { leftIsOnlyNumber = true; continue; }
            if (p[i].Kind == T.Id && !(i + 1 < p.Count && p[i + 1].Kind == T.Colon) && !IsInf(p[i].S)) leftIsOnlyNumber = false;
        }
        if (leftIsOnlyNumber) return false;
        // value must directly follow op (optionally signed)
        int after = p.Count - 1 - lastOp;
        return after == 1 || (after == 2 && p[lastOp + 1].Kind == T.Op && p[lastOp + 1].S is "+" or "-");
    }

    static Rational? NumberOrInf(List<Tok> t, ref int p, out bool inf, out bool neg)
    {
        neg = false; inf = false;
        while (p < t.Count && t[p].Kind == T.Op && t[p].S is "+" or "-") { if (t[p].S == "-") neg = !neg; p++; }
        if (p < t.Count && t[p].Kind == T.Id && IsInf(t[p].S)) { p++; inf = true; return null; }
        if (p < t.Count && t[p].Kind == T.Num) { var v = Rational.Parse(t[p++].S); return neg ? -v : v; }
        throw new FormatException("number expected");
    }

    static Rational Number(List<Tok> t, ref int p)
    {
        var v = NumberOrInf(t, ref p, out bool inf, out _);
        if (inf) throw new FormatException("infinite right-hand side");
        return v.Value;
    }

    static List<(int, Rational)> Linear(Model m, List<Tok> t, ref int p, out Rational constant)
    {
        var res = new List<(int, Rational)>();
        constant = Rational.Zero;
        while (p < t.Count)
        {
            if (t[p].Kind == T.Op && t[p].S is "<=" or ">=" or "=") break;
            bool neg = false;
            bool any = false;
            while (p < t.Count && t[p].Kind == T.Op && t[p].S is "+" or "-") { if (t[p].S == "-") neg = !neg; p++; any = true; }
            Rational coef = Rational.One; bool hasNum = false;
            if (p < t.Count && t[p].Kind == T.Num) { coef = Rational.Parse(t[p++].S); hasNum = true; }
            if (p < t.Count && t[p].Kind == T.Id && !IsInf(t[p].S))
            {
                int j = m.GetOrAddVar(t[p++].S);
                res.Add((j, neg ? -coef : coef));
            }
            else if (hasNum) constant += neg ? -coef : coef;
            else if (!any) break;
        }
        return res;
    }

    static void ApplyBound(Model m, List<Tok> t)
    {
        if (t.Count >= 2 && t[^1].Kind == T.Id && t[^1].S.ToLowerInvariant() == "free")
        {
            int j = m.GetOrAddVar(t[0].S); m.Lb[j] = null; m.Ub[j] = null; return;
        }
        int p = 0;
        if (t[0].Kind == T.Id && !IsInf(t[0].S))
        {
            int j = m.GetOrAddVar(t[0].S); p = 1;
            string op = t[p++].S;
            var v = NumberOrInf(t, ref p, out bool inf, out bool neg);
            if (op == "<=") m.Ub[j] = inf ? (neg ? throw new FormatException("ub -inf") : null) : v;
            else if (op == ">=") m.Lb[j] = inf ? null : v;
            else { m.Lb[j] = v; m.Ub[j] = v; }
            if (op == "<=" && !inf && v.Value.Sign < 0 && m.Lb[j].HasValue && m.Lb[j].Value.IsZero) { /* keep lb 0 per CPLEX */ }
        }
        else
        {
            var lv = NumberOrInf(t, ref p, out bool linf, out _);
            string op1 = t[p++].S;
            int j = m.GetOrAddVar(t[p++].S);
            if (op1 == "<=") m.Lb[j] = linf ? null : lv; else if (op1 == ">=") m.Ub[j] = linf ? null : lv; else { m.Lb[j] = lv; m.Ub[j] = lv; }
            if (p < t.Count)
            {
                string op2 = t[p++].S;
                var rv = NumberOrInf(t, ref p, out bool rinf, out _);
                if (op2 == "<=") m.Ub[j] = rinf ? null : rv; else if (op2 == ">=") m.Lb[j] = rinf ? null : rv;
            }
        }
    }
}
