package quire;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.IntFunction;

/** Command-line front end: render, dump the AST, run the spec, run the pathological-input suite. */
public final class Main {
    public static String toHtml(String markdown) {
        return new HtmlRenderer().render(new Parser().parse(markdown));
    }

    public static void main(String[] args) throws IOException {
        PrintStream out = new PrintStream(System.out, false, StandardCharsets.UTF_8);
        boolean sourcepos = false, ast = false;
        String file = null;
        for (int i = 0; i < args.length; i++) {
            switch (args[i]) {
                case "--spec": System.exit(runSpec(Path.of(args[++i]), out, args.length > i + 1 && args[i + 1].equals("-v"))); return;
                case "--pathological": runPathological(out); out.flush(); return;
                case "--bench": runBench(Path.of(args[++i]), out); return;
                case "--batch": runBatch(out, args.length > i + 1 && args[i + 1].equals("--sourcepos")); return;
                case "--sourcepos": sourcepos = true; break;
                case "--ast": ast = true; break;
                case "-h": case "--help":
                    out.println("usage: quire [--sourcepos] [--ast] [FILE]     render Markdown (stdin if no FILE)");
                    out.println("       quire --spec spec.txt [-v]           run the CommonMark spec examples");
                    out.println("       quire --pathological                 time adversarial inputs at growing sizes");
                    out.println("       quire --bench FILE                    parse+render throughput");
                    out.println("       quire --batch [--sourcepos]          NUL-separated documents in, NUL-separated HTML out");
                    out.flush();
                    return;
                default: file = args[i];
            }
        }
        String input = file == null ? readAll(System.in) : Files.readString(Path.of(file), StandardCharsets.UTF_8);
        Node doc = new Parser(sourcepos).parse(input);
        out.print(ast ? dumpAst(doc) : new HtmlRenderer(sourcepos).render(doc));
        out.flush();
    }

    private static String readAll(InputStream in) throws IOException {
        return new String(in.readAllBytes(), StandardCharsets.UTF_8);
    }

    /** Indented tree dump, one node per line. */
    public static String dumpAst(Node root) {
        StringBuilder sb = new StringBuilder();
        Node.Walker w = new Node.Walker(root);
        int depth = 0;
        while (w.next()) {
            Node n = w.node;
            if (!w.isEntering) { depth--; continue; }
            sb.append("  ".repeat(depth)).append(n.type.toString().toLowerCase());
            if (n.type.isBlock()) sb.append(" [").append(n.sourcepos()).append(']');
            if (n.type == Node.Type.HEADING) sb.append(" level=").append(n.level);
            if (n.type == Node.Type.LIST) {
                Node.ListData d = n.listData;
                sb.append(d.ordered ? " ordered start=" + d.start + " delim='" + d.delimiter + "'" : " bullet='" + d.bulletChar + "'")
                  .append(d.tight ? " tight" : " loose");
            }
            if (n.type == Node.Type.CODE_BLOCK && n.info != null) sb.append(" info=").append(quote(n.info));
            if (n.type == Node.Type.LINK || n.type == Node.Type.IMAGE) {
                sb.append(" dest=").append(quote(n.destination));
                if (!n.title.isEmpty()) sb.append(" title=").append(quote(n.title));
            }
            if (n.literal != null && !n.type.isContainer()) sb.append(' ').append(quote(n.literal));
            sb.append('\n');
            if (n.type.isContainer()) depth++;
        }
        return sb.toString();
    }

    private static String quote(String s) {
        return '"' + s.replace("\\", "\\\\").replace("\n", "\\n").replace("\t", "\\t").replace("\"", "\\\"") + '"';
    }

    // ---- spec runner -----------------------------------------------------------------------------

    record Example(int number, String section, String markdown, String html) {}

    static List<Example> readSpec(Path p) throws IOException {
        List<String> lines = Files.readAllLines(p, StandardCharsets.UTF_8);
        List<Example> examples = new ArrayList<>();
        String fence = "```````````````````````````````` example";
        String endFence = "````````````````````````````````";
        String section = "";
        int state = 0;
        StringBuilder md = new StringBuilder(), html = new StringBuilder();
        for (String line : lines) {
            if (state == 0) {
                if (line.startsWith("#")) section = line.replaceFirst("^#+ *", "");
                else if (line.equals(fence)) state = 1;
            } else if (state == 1) {
                if (line.equals(".")) state = 2;
                else md.append(line).append('\n');
            } else {
                if (line.equals(endFence)) {
                    examples.add(new Example(examples.size() + 1, section,
                            md.toString().replace('→', '\t'), html.toString().replace('→', '\t')));
                    md.setLength(0);
                    html.setLength(0);
                    state = 0;
                } else {
                    html.append(line).append('\n');
                }
            }
        }
        return examples;
    }

    static int runSpec(Path specFile, PrintStream out, boolean verbose) throws IOException {
        List<Example> examples = readSpec(specFile);
        Map<String, int[]> bySection = new LinkedHashMap<>();
        int pass = 0;
        for (Example ex : examples) {
            String got;
            try {
                got = toHtml(ex.markdown());
            } catch (RuntimeException e) {
                got = "EXCEPTION " + e;
            }
            boolean ok = got.equals(ex.html());
            int[] c = bySection.computeIfAbsent(ex.section(), k -> new int[2]);
            c[1]++;
            if (ok) { c[0]++; pass++; }
            else if (verbose) {
                out.printf("--- example %d (%s)%n%s=== expected%n%s=== got%n%s%n", ex.number(), ex.section(),
                        ex.markdown(), ex.html(), got);
            }
        }
        for (var e : bySection.entrySet()) {
            out.printf("  %-40s %3d/%3d%n", e.getKey(), e.getValue()[0], e.getValue()[1]);
        }
        out.printf("%d/%d spec examples pass (exact byte comparison, no normalization)%n", pass, examples.size());
        out.flush();
        return pass == examples.size() ? 0 : 1;
    }

    // ---- batch mode for the differential fuzzer ----------------------------------------------------

    static void runBatch(PrintStream out, boolean sourcepos) throws IOException {
        String all = readAll(System.in);
        String[] docs = all.split("\0", -1);
        int count = all.endsWith("\0") ? docs.length - 1 : docs.length;
        ByteArrayOutputStream buf = new ByteArrayOutputStream();
        for (int i = 0; i < count; i++) {
            String html;
            try {
                html = new HtmlRenderer(sourcepos).render(new Parser(sourcepos).parse(docs[i]));
            } catch (Throwable t) {
                html = "QUIRE-CRASH " + t;
            }
            buf.writeBytes(html.getBytes(StandardCharsets.UTF_8));
            buf.write(0);
        }
        out.write(buf.toByteArray());
        out.flush();
    }

    static void runBench(Path p, PrintStream out) throws IOException {
        String in = Files.readString(p, StandardCharsets.UTF_8);
        long bytes = in.getBytes(StandardCharsets.UTF_8).length;
        for (int i = 0; i < 30; i++) toHtml(in); // JIT warm-up
        int iters = 0;
        long t0 = System.nanoTime(), t;
        do {
            toHtml(in);
            iters++;
            t = System.nanoTime() - t0;
        } while (t < 3_000_000_000L);
        double sec = t / 1e9;
        out.printf("%s: %d bytes x %d iterations in %.2f s = %.1f MB/s (%.2f ms per document)%n",
                p.getFileName(), bytes, iters, sec, bytes * iters / sec / 1e6, sec * 1000 / iters);
        out.flush();
    }

    // ---- pathological inputs (after cmark's test/pathological_tests.py) ----------------------------

    static void runPathological(PrintStream out) {
        Map<String, IntFunction<String>> cases = new LinkedHashMap<>();
        cases.put("nested strong emph", n -> "*a **a ".repeat(n) + "b" + " a** a*".repeat(n));
        cases.put("many emph closers, no openers", n -> "a_ ".repeat(n));
        cases.put("many emph openers, no closers", n -> "_a ".repeat(n));
        cases.put("many 3-multiple delimiter runs", n -> "a**b" + "c* ".repeat(n));
        cases.put("link openers + emph closers", n -> "[ a_".repeat(n));
        cases.put("pattern [ (](", n -> "[ (](".repeat(n));
        cases.put("nested brackets", n -> "[".repeat(n) + "a" + "]".repeat(n));
        cases.put("nested block quotes", n -> "> ".repeat(n) + "a");
        cases.put("U+0000 in input", n -> "abc\u0000de\u0000".repeat(n));
        cases.put("backticks of every length", n -> {
            StringBuilder sb = new StringBuilder();
            for (int i = 1; sb.length() < 2 * n; i++) sb.append('e').append("`".repeat(i));
            return sb.toString();
        });
        cases.put("unclosed links <", n -> "[a](<b".repeat(n));
        cases.put("unclosed links", n -> "[a](b".repeat(n));
        cases.put("unclosed <!--", n -> "</" + "<!--".repeat(n));
        cases.put("unclosed <?", n -> "a<?".repeat(n));
        cases.put("unclosed <![CDATA[", n -> "a<![CDATA[".repeat(n));
        cases.put("unclosed <!A", n -> "a<!A".repeat(n));
        cases.put("many link ref definitions", n -> "[a]: u\n".repeat(n));
        cases.put("many references", n -> "[x]: /u\n\n" + "[x]".repeat(n));
        cases.put("nested images", n -> "![".repeat(n) + "a" + "](b)".repeat(n));
        cases.put("deeply nested list items", n -> "- ".repeat(n / 2) + "a");
        cases.put("tag with many attributes", n -> "x <a" + " b=c".repeat(n / 4) + ">");
        cases.put("deeply nested ordered items", n -> "1. ".repeat(n / 3) + "a");
        cases.put("deeply nested block quotes+lists", n -> "> - ".repeat(n / 4) + "a");
        cases.put("emph in links", n -> "[*a](b) ".repeat(n));
        cases.put("unclosed fences", n -> "```\n".repeat(n));
        cases.put("tab-indented list items", n -> "-\t-\t-\ta\n".repeat(n));

        int[] sizes = {10_000, 40_000, 160_000};
        // warm-up so the JIT does not distort the smallest size
        for (var c : cases.values()) toHtml(c.apply(2000));
        out.printf("%-34s %10s %10s %10s   %s%n", "case", "n=10k", "n=40k", "n=160k", "exponent k in t ~ n^k");
        boolean allLinear = true;
        for (var e : cases.entrySet()) {
            double[] ms = new double[sizes.length];
            for (int i = 0; i < sizes.length; i++) {
                String in = e.getValue().apply(sizes[i]);
                long best = Long.MAX_VALUE;
                for (int r = 0; r < 3; r++) {
                    long t0 = System.nanoTime();
                    toHtml(in);
                    best = Math.min(best, System.nanoTime() - t0);
                }
                ms[i] = best / 1e6;
            }
            double k = Math.log(ms[2] / Math.max(ms[0], 0.05)) / Math.log(16);
            boolean linear = k < 1.5; // linear = 1.0, quadratic = 2.0
            allLinear &= linear;
            out.printf("%-34s %8.1fms %8.1fms %8.1fms   %5.2f %s%n", e.getKey(), ms[0], ms[1], ms[2], k,
                    linear ? "" : "<-- SUPERLINEAR");
        }
        out.println(allLinear ? "all cases scale (near-)linearly: every exponent < 1.5 (a quadratic case would show ~2.0)"
                : "SOME CASES ARE SUPERLINEAR");
    }
}
