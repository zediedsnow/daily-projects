package quire;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

import quire.Node.Type;

/**
 * Inline parsing: one left-to-right pass that emits text/code/autolink/html nodes and records '*', '_'
 * delimiter runs and '[' / '![' openers on two stacks; links are resolved when ']' is seen and emphasis
 * by the "process emphasis" procedure of the spec (with the rule-of-3 and openers_bottom optimization).
 * Every scan that could otherwise go quadratic on adversarial input is guarded (see README).
 */
final class InlineParser {
    private static final String WS = "[ \\t\\n]";
    private static final String TAG_NAME = "[A-Za-z][A-Za-z0-9-]*";
    private static final String ATTR_NAME = "[a-zA-Z_:][a-zA-Z0-9:._-]*";
    private static final String ATTR_VALUE = "(?:[^ \\t\\n\\r\"'=<>`]++|'[^']*+'|\"[^\"]*+\")";
    private static final String ATTRIBUTE = "(?:" + WS + "++" + ATTR_NAME + "(?:" + WS + "*+=" + WS + "*+" + ATTR_VALUE + ")?+)";
    static final String OPEN_TAG = "<" + TAG_NAME + ATTRIBUTE + "*+" + WS + "*+/?>";
    static final String CLOSE_TAG = "</" + TAG_NAME + WS + "*+>";
    private static final Pattern OPEN_TAG_RE = Pattern.compile(OPEN_TAG);
    private static final Pattern CLOSE_TAG_RE = Pattern.compile(CLOSE_TAG);
    private static final Pattern EMAIL_AUTOLINK = Pattern.compile(
            "<([a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?"
            + "(?:\\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*)>");
    private static final Pattern URI_AUTOLINK = Pattern.compile("<[A-Za-z][A-Za-z0-9.+-]{1,31}:[^<>\\x00-\\x20\\x7f]*>");
    /** Balanced-parenthesis nesting limit inside bare link destinations (cmark uses the same bound). */
    private static final int MAX_PAREN_DEPTH = 32;

    private static final class Delimiter {
        char cc;
        int numDelims, origDelims;
        Node node;
        Delimiter previous, next;
        boolean canOpen, canClose;
    }

    private static final class Bracket {
        Node node;
        Bracket previous;
        Delimiter previousDelimiter;
        int index;
        boolean image, active = true, bracketAfter;
    }

    private final Map<String, String[]> refmap;
    private String subject;
    private int pos;
    private Delimiter delimiters;
    private Bracket brackets;

    // memo tables guarding against quadratic rescans
    private Map<Integer, int[]> backtickRuns;   // run length -> sorted start offsets
    private int noCommentEndFrom, noPiEndFrom, noCdataEndFrom, noDeclEndFrom;

    InlineParser(Map<String, String[]> refmap) { this.refmap = refmap; }

    // ---- entry points -----------------------------------------------------------------------------

    void parse(Node block, String content) {
        int a = 0, b = content.length();
        while (a < b && isSpaceTabNl(content.charAt(a))) a++;
        while (b > a && isSpaceTabNl(content.charAt(b - 1))) b--;
        reset(content.substring(a, b));
        while (parseInline(block)) { }
        processEmphasis(null);
    }

    private static boolean isSpaceTabNl(char c) { return c == ' ' || c == '\t' || c == '\n'; }

    private void reset(String s) {
        subject = s;
        pos = 0;
        delimiters = null;
        brackets = null;
        backtickRuns = null;
        noCommentEndFrom = noPiEndFrom = noCdataEndFrom = noDeclEndFrom = Integer.MAX_VALUE;
    }

    /**
     * Tries to parse a link reference definition at offset from of s; on success records it (first
     * definition wins) and returns the offset just past it, else 0. Repeated calls on the same string
     * share the scan memos, so a paragraph of n definitions is parsed in linear time.
     */
    int parseReference(String s, int from) {
        if (s != subject) reset(s);
        pos = from;
        int startpos = from;
        int n = parseLinkLabel();
        if (n == 0) return 0;
        String rawLabel = subject.substring(startpos, startpos + n);
        if (peek() != ':') return 0;
        pos++;
        spnl();
        String dest = parseLinkDestination();
        if (dest == null) return 0;
        int beforeTitle = pos;
        spnl();
        String title = null;
        if (pos != beforeTitle) title = parseLinkTitle();
        if (title == null) pos = beforeTitle;
        boolean atLineEnd = spaceToLineEnd();
        if (!atLineEnd) {
            if (title == null) return 0;
            title = null; // title not followed by line end: try again without it
            pos = beforeTitle;
            if (!spaceToLineEnd()) return 0;
        }
        String norm = Text.normalizeLabel(rawLabel);
        if (norm.isEmpty()) return 0;
        refmap.putIfAbsent(norm, new String[] {dest, title == null ? "" : title});
        return pos;
    }

    private boolean spaceToLineEnd() {
        int p = pos;
        while (p < subject.length() && Text.isSpaceOrTab(subject.charAt(p))) p++;
        if (p == subject.length()) { pos = p; return true; }
        if (subject.charAt(p) == '\n') { pos = p + 1; return true; }
        return false;
    }

    // ---- scanning helpers ---------------------------------------------------------------------------

    private int peek() { return pos < subject.length() ? subject.charAt(pos) : -1; }

    private String match(Pattern p) {
        Matcher m = p.matcher(subject);
        m.region(pos, subject.length());
        if (!m.lookingAt()) return null;
        pos = m.end();
        return m.group();
    }

    private void spnl() {
        while (pos < subject.length() && Text.isSpaceOrTab(subject.charAt(pos))) pos++;
        if (pos < subject.length() && subject.charAt(pos) == '\n') {
            pos++;
            while (pos < subject.length() && Text.isSpaceOrTab(subject.charAt(pos))) pos++;
        }
    }

    private void append(Node block, Node child) { block.appendChild(child); }

    // ---- the inline dispatcher ----------------------------------------------------------------------

    private boolean parseInline(Node block) {
        int c = peek();
        if (c == -1) return false;
        boolean res;
        switch (c) {
            case '\n': res = parseNewline(block); break;
            case '\\': res = parseBackslash(block); break;
            case '`': res = parseBackticks(block); break;
            case '*': case '_': res = handleDelim((char) c, block); break;
            case '[': res = parseOpenBracket(block); break;
            case '!': res = parseBang(block); break;
            case ']': res = parseCloseBracket(block); break;
            case '<': res = parseAutolink(block) || parseHtmlTag(block); break;
            case '&': res = parseEntity(block); break;
            default: res = parseString(block); break;
        }
        if (!res) {
            pos++;
            append(block, Node.text(String.valueOf((char) c)));
        }
        return true;
    }

    private static boolean isSpecial(char c) {
        switch (c) {
            case '\n': case '\\': case '`': case '*': case '_': case '[': case '!': case ']': case '<': case '&':
                return true;
            default:
                return false;
        }
    }

    private boolean parseString(Node block) {
        int start = pos;
        while (pos < subject.length() && !isSpecial(subject.charAt(pos))) pos++;
        if (pos == start) return false;
        append(block, Node.text(subject.substring(start, pos)));
        return true;
    }

    private boolean parseNewline(Node block) {
        pos++;
        Node last = block.lastChild;
        if (last != null && last.type == Type.TEXT && last.literal.endsWith(" ")) {
            String lit = last.literal;
            boolean hard = lit.length() >= 2 && lit.charAt(lit.length() - 2) == ' ';
            int e = lit.length();
            while (e > 0 && lit.charAt(e - 1) == ' ') e--;
            last.literal = lit.substring(0, e);
            append(block, new Node(hard ? Type.LINEBREAK : Type.SOFTBREAK));
        } else {
            append(block, new Node(Type.SOFTBREAK));
        }
        while (pos < subject.length() && subject.charAt(pos) == ' ') pos++;
        return true;
    }

    private boolean parseBackslash(Node block) {
        pos++;
        if (peek() == '\n') {
            pos++;
            append(block, new Node(Type.LINEBREAK));
        } else if (pos < subject.length() && Text.isAsciiPunct(subject.charAt(pos))) {
            append(block, Node.text(String.valueOf(subject.charAt(pos))));
            pos++;
        } else {
            append(block, Node.text("\\"));
        }
        return true;
    }

    /** Lazily indexes every maximal backtick run so closer lookup is a binary search, not a rescan. */
    private int findBacktickCloser(int from, int len) {
        if (backtickRuns == null) {
            Map<Integer, List<Integer>> tmp = new HashMap<>();
            int i = 0, n = subject.length();
            while (i < n) {
                if (subject.charAt(i) == '`') {
                    int j = i;
                    while (j < n && subject.charAt(j) == '`') j++;
                    tmp.computeIfAbsent(j - i, k -> new ArrayList<>()).add(i);
                    i = j;
                } else {
                    i++;
                }
            }
            backtickRuns = new HashMap<>();
            tmp.forEach((k, v) -> backtickRuns.put(k, v.stream().mapToInt(Integer::intValue).toArray()));
        }
        int[] starts = backtickRuns.get(len);
        if (starts == null) return -1;
        int idx = Arrays.binarySearch(starts, from);
        if (idx < 0) idx = -idx - 1;
        return idx < starts.length ? starts[idx] : -1;
    }

    private boolean parseBackticks(Node block) {
        int start = pos;
        while (pos < subject.length() && subject.charAt(pos) == '`') pos++;
        int len = pos - start;
        int afterOpen = pos;
        int closer = findBacktickCloser(afterOpen, len);
        if (closer < 0) {
            append(block, Node.text(subject.substring(start, afterOpen)));
            return true;
        }
        String contents = subject.substring(afterOpen, closer).replace('\n', ' ');
        boolean allSpaces = contents.chars().allMatch(ch -> ch == ' ');
        if (!contents.isEmpty() && !allSpaces && contents.charAt(0) == ' ' && contents.charAt(contents.length() - 1) == ' ') {
            contents = contents.substring(1, contents.length() - 1);
        }
        Node code = new Node(Type.CODE);
        code.literal = contents;
        append(block, code);
        pos = closer + len;
        return true;
    }

    // ---- emphasis -----------------------------------------------------------------------------------

    private boolean handleDelim(char cc, Node block) {
        int start = pos;
        while (pos < subject.length() && subject.charAt(pos) == cc) pos++;
        int num = pos - start;
        int before = start == 0 ? '\n' : subject.codePointBefore(start);
        int after = pos >= subject.length() ? '\n' : subject.codePointAt(pos);
        boolean afterWs = Text.isUnicodeWhitespace(after), afterP = Text.isPunct(after);
        boolean beforeWs = Text.isUnicodeWhitespace(before), beforeP = Text.isPunct(before);
        boolean left = !afterWs && (!afterP || beforeWs || beforeP);
        boolean right = !beforeWs && (!beforeP || afterWs || afterP);
        boolean canOpen, canClose;
        if (cc == '_') {
            canOpen = left && (!right || beforeP);
            canClose = right && (!left || afterP);
        } else {
            canOpen = left;
            canClose = right;
        }
        Node node = Node.text(subject.substring(start, pos));
        append(block, node);
        if (canOpen || canClose) {
            Delimiter d = new Delimiter();
            d.cc = cc;
            d.numDelims = d.origDelims = num;
            d.node = node;
            d.previous = delimiters;
            d.canOpen = canOpen;
            d.canClose = canClose;
            if (delimiters != null) delimiters.next = d;
            delimiters = d;
        }
        return true;
    }

    private void removeDelimiter(Delimiter d) {
        if (d.previous != null) d.previous.next = d.next;
        if (d.next == null) delimiters = d.previous;
        else d.next.previous = d.previous;
    }

    private void processEmphasis(Delimiter stackBottom) {
        Delimiter[] openersBottom = new Delimiter[12];
        Arrays.fill(openersBottom, stackBottom);
        Delimiter closer = delimiters;
        while (closer != null && closer.previous != stackBottom) closer = closer.previous;
        while (closer != null) {
            if (!closer.canClose) {
                closer = closer.next;
                continue;
            }
            int bottomIdx = (closer.cc == '_' ? 0 : 6) + (closer.canOpen ? 3 : 0) + (closer.origDelims % 3);
            Delimiter opener = closer.previous;
            boolean found = false;
            while (opener != null && opener != stackBottom && opener != openersBottom[bottomIdx]) {
                boolean oddMatch = (closer.canOpen || opener.canClose) && closer.origDelims % 3 != 0
                        && (opener.origDelims + closer.origDelims) % 3 == 0;
                if (opener.cc == closer.cc && opener.canOpen && !oddMatch) {
                    found = true;
                    break;
                }
                opener = opener.previous;
            }
            Delimiter oldCloser = closer;
            if (found) {
                int use = closer.numDelims >= 2 && opener.numDelims >= 2 ? 2 : 1;
                Node openerInl = opener.node, closerInl = closer.node;
                opener.numDelims -= use;
                closer.numDelims -= use;
                openerInl.literal = openerInl.literal.substring(0, openerInl.literal.length() - use);
                closerInl.literal = closerInl.literal.substring(0, closerInl.literal.length() - use);
                Node emph = new Node(use == 1 ? Type.EMPH : Type.STRONG);
                Node tmp = openerInl.next;
                while (tmp != null && tmp != closerInl) {
                    Node nx = tmp.next;
                    emph.appendChild(tmp);
                    tmp = nx;
                }
                openerInl.insertAfter(emph);
                if (opener.next != closer) { // remove delimiters between opener and closer
                    opener.next = closer;
                    closer.previous = opener;
                }
                if (opener.numDelims == 0) {
                    openerInl.unlink();
                    removeDelimiter(opener);
                }
                if (closer.numDelims == 0) {
                    closerInl.unlink();
                    Delimiter nx = closer.next;
                    removeDelimiter(closer);
                    closer = nx;
                }
            } else {
                closer = closer.next;
                openersBottom[bottomIdx] = oldCloser.previous;
                if (!oldCloser.canOpen) removeDelimiter(oldCloser);
            }
        }
        while (delimiters != null && delimiters != stackBottom) removeDelimiter(delimiters);
    }

    // ---- links and images ---------------------------------------------------------------------------

    private void addBracket(Node node, int index, boolean image) {
        if (brackets != null) brackets.bracketAfter = true;
        Bracket b = new Bracket();
        b.node = node;
        b.previous = brackets;
        b.previousDelimiter = delimiters;
        b.index = index;
        b.image = image;
        brackets = b;
    }

    private boolean parseOpenBracket(Node block) {
        int start = pos++;
        Node node = Node.text("[");
        append(block, node);
        addBracket(node, start, false);
        return true;
    }

    private boolean parseBang(Node block) {
        int start = pos++;
        if (peek() == '[') {
            pos++;
            Node node = Node.text("![");
            append(block, node);
            addBracket(node, start + 1, true);
        } else {
            append(block, Node.text("!"));
        }
        return true;
    }

    /** Returns length of a link label starting at pos (including brackets), or 0. Advances pos on success. */
    private int parseLinkLabel() {
        if (peek() != '[') return 0;
        int p = pos + 1, n = subject.length(), units = 0;
        while (p < n && units <= 1000) {
            char c = subject.charAt(p);
            if (c == ']') {
                if (p - pos + 1 > 1001) return 0;
                int len = p - pos + 1;
                pos = p + 1;
                return len;
            }
            if (c == '[') return 0;
            if (c == '\\') {
                if (p + 1 >= n) return 0;
                p += 2;
            } else {
                p++;
            }
            units++;
        }
        return 0;
    }

    private String parseLinkDestination() {
        int n = subject.length();
        if (peek() == '<') {
            int p = pos + 1;
            while (p < n) {
                char c = subject.charAt(p);
                if (c == '>') {
                    String raw = subject.substring(pos + 1, p);
                    pos = p + 1;
                    return Text.normalizeUri(Text.unescape(raw));
                }
                if (c == '<' || c == '\n') return null;
                if (c == '\\' && p + 1 < n && Text.isAsciiPunct(subject.charAt(p + 1))) p += 2;
                else p++;
            }
            return null;
        }
        int save = pos, depth = 0, p = pos;
        while (p < n) {
            char c = subject.charAt(p);
            if (c == '\\' && p + 1 < n && Text.isAsciiPunct(subject.charAt(p + 1))) {
                p += 2;
            } else if (c == '(') {
                if (++depth > MAX_PAREN_DEPTH) return null;
                p++;
            } else if (c == ')') {
                if (depth == 0) break;
                depth--;
                p++;
            } else if (c <= 0x20 || c == 0x7f) {
                break;
            } else {
                p++;
            }
        }
        if (p == save && (p >= n || subject.charAt(p) != ')')) return null;
        if (depth != 0) return null;
        pos = p;
        return Text.normalizeUri(Text.unescape(subject.substring(save, p)));
    }

    private String parseLinkTitle() {
        int q = peek();
        char close;
        if (q == '"' || q == '\'') close = (char) q;
        else if (q == '(') close = ')';
        else return null;
        int p = pos + 1, n = subject.length();
        while (p < n) {
            char c = subject.charAt(p);
            if (c == '\\' && p + 1 < n) {
                p += 2;
                continue;
            }
            if (c == close) {
                String raw = subject.substring(pos + 1, p);
                pos = p + 1;
                return Text.unescape(raw);
            }
            if (q == '(' && c == '(') return null;
            p++;
        }
        return null;
    }

    private boolean parseCloseBracket(Node block) {
        pos++;
        int startpos = pos;
        Bracket opener = brackets;
        if (opener == null) {
            append(block, Node.text("]"));
            return true;
        }
        if (!opener.active) {
            append(block, Node.text("]"));
            brackets = opener.previous;
            return true;
        }
        boolean isImage = opener.image;
        String dest = null, title = null;
        boolean matched = false;
        int savepos = pos;

        if (peek() == '(') { // inline link
            pos++;
            spnl();
            if ((dest = parseLinkDestination()) != null) {
                spnl();
                char prevc = subject.charAt(pos - 1);
                if (prevc == ' ' || prevc == '\t' || prevc == '\n') title = parseLinkTitle();
                spnl();
                if (peek() == ')') {
                    pos++;
                    matched = true;
                }
            }
            if (!matched) {
                pos = savepos;
                title = null;
            }
        }
        if (!matched) { // reference link
            int beforeLabel = pos;
            int n = parseLinkLabel();
            String refLabel = null;
            if (n > 2) refLabel = subject.substring(beforeLabel, beforeLabel + n);
            else if (!opener.bracketAfter) refLabel = subject.substring(opener.index, startpos);
            if (n == 0) pos = savepos;
            if (refLabel != null && refLabel.length() <= 1001) {
                String[] link = refmap.get(Text.normalizeLabel(refLabel));
                if (link != null) {
                    dest = link[0];
                    title = link[1];
                    matched = true;
                }
            }
        }
        if (!matched) {
            brackets = opener.previous;
            pos = startpos;
            append(block, Node.text("]"));
            return true;
        }
        Node node = new Node(isImage ? Type.IMAGE : Type.LINK);
        node.destination = dest;
        node.title = title == null ? "" : title;
        Node tmp = opener.node.next;
        while (tmp != null) {
            Node nx = tmp.next;
            node.appendChild(tmp);
            tmp = nx;
        }
        append(block, node);
        processEmphasis(opener.previousDelimiter);
        brackets = opener.previous;
        opener.node.unlink();
        if (!isImage) { // no links inside links: deactivate earlier link openers
            for (Bracket b = brackets; b != null; b = b.previous) if (!b.image) b.active = false;
        }
        return true;
    }

    // ---- autolinks, raw HTML, entities ----------------------------------------------------------------

    private boolean parseAutolink(Node block) {
        String m;
        String dest;
        if ((m = match(EMAIL_AUTOLINK)) != null) {
            dest = m.substring(1, m.length() - 1);
            Node link = new Node(Type.LINK);
            link.destination = Text.normalizeUri("mailto:" + dest);
            link.title = "";
            link.appendChild(Node.text(dest));
            append(block, link);
            return true;
        }
        if ((m = match(URI_AUTOLINK)) != null) {
            dest = m.substring(1, m.length() - 1);
            Node link = new Node(Type.LINK);
            link.destination = Text.normalizeUri(dest);
            link.title = "";
            link.appendChild(Node.text(dest));
            append(block, link);
            return true;
        }
        return false;
    }

    /** Length of the raw HTML construct starting at pos, or -1. */
    private int scanHtml() {
        int n = subject.length();
        if (pos + 1 >= n) return -1;
        char c1 = subject.charAt(pos + 1);
        if (c1 == '!') {
            if (subject.startsWith("<!--", pos)) {
                if (subject.startsWith(">", pos + 4)) return 5;
                if (subject.startsWith("->", pos + 4)) return 6;
                if (pos + 4 >= noCommentEndFrom) return -1;
                int e = subject.indexOf("-->", pos + 4);
                if (e < 0) { noCommentEndFrom = pos + 4; return -1; }
                return e + 3 - pos;
            }
            if (subject.startsWith("<![CDATA[", pos)) {
                if (pos + 9 >= noCdataEndFrom) return -1;
                int e = subject.indexOf("]]>", pos + 9);
                if (e < 0) { noCdataEndFrom = pos + 9; return -1; }
                return e + 3 - pos;
            }
            if (pos + 2 < n && isAsciiLetter(subject.charAt(pos + 2))) {
                if (pos + 2 >= noDeclEndFrom) return -1;
                int e = subject.indexOf('>', pos + 2);
                if (e < 0) { noDeclEndFrom = pos + 2; return -1; }
                return e + 1 - pos;
            }
            return -1;
        }
        if (c1 == '?') {
            if (pos + 2 >= noPiEndFrom) return -1;
            int e = subject.indexOf("?>", pos + 2);
            if (e < 0) { noPiEndFrom = pos + 2; return -1; }
            return e + 2 - pos;
        }
        Pattern p = c1 == '/' ? CLOSE_TAG_RE : isAsciiLetter(c1) ? OPEN_TAG_RE : null;
        if (p == null) return -1;
        Matcher m = p.matcher(subject);
        m.region(pos, n);
        return m.lookingAt() ? m.end() - pos : -1;
    }

    private static boolean isAsciiLetter(char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'); }

    private boolean parseHtmlTag(Node block) {
        int len = scanHtml();
        if (len < 0) return false;
        Node h = new Node(Type.HTML_INLINE);
        h.literal = subject.substring(pos, pos + len);
        pos += len;
        append(block, h);
        return true;
    }

    private boolean parseEntity(Node block) {
        Matcher m = Text.ENTITY.matcher(subject);
        m.region(pos, subject.length());
        if (!m.lookingAt()) return false;
        String decoded = Text.decodeEntity(m.group());
        if (decoded == null) return false;
        pos = m.end();
        append(block, Node.text(decoded));
        return true;
    }
}
