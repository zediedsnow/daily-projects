using System;
using System.Globalization;
using System.Numerics;

namespace Pivot;

/// <summary>Exact rational number p/q with q &gt; 0 and gcd(p, q) = 1.</summary>
public readonly struct Rational : IComparable<Rational>, IEquatable<Rational>
{
    public readonly BigInteger Num;
    public readonly BigInteger Den;

    public static readonly Rational Zero = new(BigInteger.Zero, BigInteger.One, true);
    public static readonly Rational One = new(BigInteger.One, BigInteger.One, true);

    Rational(BigInteger n, BigInteger d, bool _) { Num = n; Den = d; }

    public Rational(BigInteger n, BigInteger d)
    {
        if (d.IsZero) throw new DivideByZeroException();
        if (d.Sign < 0) { n = -n; d = -d; }
        if (n.IsZero) { Num = 0; Den = 1; return; }
        var g = BigInteger.GreatestCommonDivisor(n, d);
        if (!g.IsOne) { n /= g; d /= g; }
        Num = n; Den = d;
    }

    public Rational(long n) { Num = n; Den = BigInteger.One; }

    public bool IsZero => Num.IsZero;
    public int Sign => Num.Sign;
    public bool IsInteger => Den.IsOne;

    public static Rational operator +(Rational a, Rational b)
    {
        if (a.Num.IsZero) return b;
        if (b.Num.IsZero) return a;
        if (a.Den.IsOne && b.Den.IsOne) return new Rational(a.Num + b.Num, BigInteger.One, true);
        return new Rational(a.Num * b.Den + b.Num * a.Den, a.Den * b.Den);
    }
    public static Rational operator -(Rational a, Rational b) => a + (-b);
    public static Rational operator -(Rational a) => new(-a.Num, a.Den, true);
    public static Rational operator *(Rational a, Rational b)
    {
        if (a.Num.IsZero || b.Num.IsZero) return Zero;
        if (a.Den.IsOne && b.Den.IsOne) return new Rational(a.Num * b.Num, BigInteger.One, true);
        return new Rational(a.Num * b.Num, a.Den * b.Den);
    }
    public static Rational operator /(Rational a, Rational b) => new(a.Num * b.Den, a.Den * b.Num);
    public static bool operator <(Rational a, Rational b) => a.CompareTo(b) < 0;
    public static bool operator >(Rational a, Rational b) => a.CompareTo(b) > 0;
    public static bool operator <=(Rational a, Rational b) => a.CompareTo(b) <= 0;
    public static bool operator >=(Rational a, Rational b) => a.CompareTo(b) >= 0;
    public static bool operator ==(Rational a, Rational b) => a.Equals(b);
    public static bool operator !=(Rational a, Rational b) => !a.Equals(b);

    public int CompareTo(Rational o) => (Num * o.Den).CompareTo(o.Num * Den);
    public bool Equals(Rational o) => Num == o.Num && Den == o.Den;
    public override bool Equals(object obj) => obj is Rational r && Equals(r);
    public override int GetHashCode() => HashCode.Combine(Num, Den);

    public static Rational Floor(Rational a) => new(BigInteger.Divide(a.Num - (a.Num.Sign < 0 ? a.Den - 1 : 0), a.Den), BigInteger.One, true);

    static readonly BigInteger Two53 = BigInteger.One << 53;

    /// <summary>Correctly rounded conversion (one IEEE division when both parts are exact doubles).</summary>
    public double ToDouble()
    {
        if (Den.IsOne && BigInteger.Abs(Num) <= Two53) return (double)Num;
        if (BigInteger.Abs(Num) <= Two53 && Den <= Two53) return (double)Num / (double)Den;
        // general case: 40 significant digits, then the correctly rounded decimal parse
        return double.Parse(ToScientific(40), NumberStyles.Float, CultureInfo.InvariantCulture);
    }

    string ToScientific(int digits)
    {
        if (Num.IsZero) return "0";
        var a = BigInteger.Abs(Num);
        int e = (int)Math.Floor(BigInteger.Log10(a) - BigInteger.Log10(Den));
        int shift = digits - 1 - e;
        BigInteger q = shift >= 0 ? BigInteger.Divide(a * BigInteger.Pow(10, shift), Den) : BigInteger.Divide(a, Den * BigInteger.Pow(10, -shift));
        return (Num.Sign < 0 ? "-" : "") + q.ToString() + "e" + (-shift).ToString(CultureInfo.InvariantCulture);
    }

    /// <summary>Exact decimal text if the denominator is 2^a 5^b, else null.</summary>
    public string ToExactDecimal()
    {
        if (Den.IsOne) return Num.ToString();
        var d = Den; int twos = 0, fives = 0;
        while (d.IsEven) { d >>= 1; twos++; }
        while ((d % 5).IsZero) { d /= 5; fives++; }
        if (!d.IsOne) return null;
        int k = Math.Max(twos, fives);
        var scaled = Num * BigInteger.Pow(10, k) / Den;   // exact
        string sgn = scaled.Sign < 0 ? "-" : "";
        string digs = BigInteger.Abs(scaled).ToString().PadLeft(k + 1, '0');
        return sgn + digs.Substring(0, digs.Length - k) + "." + digs.Substring(digs.Length - k);
    }

    /// <summary>The exact value of a double (every finite double is a dyadic rational).</summary>
    public static Rational FromDouble(double v)
    {
        if (double.IsNaN(v) || double.IsInfinity(v)) throw new ArgumentException("non-finite");
        if (v == 0) return Zero;
        long bits = BitConverter.DoubleToInt64Bits(v);
        bool neg = bits < 0;
        int exp = (int)((bits >> 52) & 0x7FF);
        long mant = bits & 0xFFFFFFFFFFFFFL;
        if (exp == 0) exp++; else mant |= 1L << 52;
        exp -= 1075;
        BigInteger n = mant;
        if (neg) n = -n;
        return exp >= 0 ? new Rational(n << exp, BigInteger.One) : new Rational(n, BigInteger.One << -exp);
    }

    /// <summary>Parse a decimal literal such as "-12.5e-3" exactly.</summary>
    public static Rational Parse(string s)
    {
        s = s.Trim();
        int e = s.IndexOfAny(new[] { 'e', 'E', 'd', 'D' });
        int exp10 = 0;
        if (e >= 0) { exp10 = int.Parse(s.Substring(e + 1), CultureInfo.InvariantCulture); s = s.Substring(0, e); }
        bool neg = false;
        if (s.StartsWith("+")) s = s.Substring(1);
        else if (s.StartsWith("-")) { neg = true; s = s.Substring(1); }
        int dot = s.IndexOf('.');
        if (dot >= 0) { exp10 -= s.Length - dot - 1; s = s.Remove(dot, 1); }
        if (s.Length == 0) s = "0";
        var n = BigInteger.Parse(s, CultureInfo.InvariantCulture);
        if (neg) n = -n;
        return exp10 >= 0 ? new Rational(n * BigInteger.Pow(10, exp10), BigInteger.One)
                          : new Rational(n, BigInteger.Pow(10, -exp10));
    }

    public override string ToString() => Den.IsOne ? Num.ToString() : $"{Num}/{Den}";
}
