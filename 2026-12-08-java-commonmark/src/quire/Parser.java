package quire;

import java.util.HashMap;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

import quire.Node.Type;

/**
 * CommonMark 0.31.2 parser. Phase 1 (this class) builds the block structure line by line, keeping the
 * chain of open containers; phase 2 ({@link InlineParser}) parses paragraph and heading text.
 */
public final class Parser {
    private static final int CODE_INDENT = 4;

    private static final Pattern ATX = Pattern.compile("#{1,6}(?:[ \\t]+|\\z)");
    private static final Pattern ATX_TRAIL_ONLY = Pattern.compile("^[ \\t]*#+[ \\t]*\\z");
    private static final Pattern ATX_TRAIL = Pattern.compile("[ \\t]+#+[ \\t]*\\z");
    private static final Pattern CODE_FENCE = Pattern.compile("`{3,}(?![\\s\\S]*`)|~{3,}");
    private static final Pattern CLOSING_FENCE = Pattern.compile("(?:`{3,}|~{3,})(?=[ \\t]*\\z)");
    private static final Pattern SETEXT = Pattern.compile("(?:=+|-+)[ \\t]*\\z");
    private static final Pattern ORDERED = Pattern.compile("(\\d{1,9})([.)])");

    private static final String BLOCK_TAGS = "address|article|aside|base|basefont|blockquote|body|caption|center|col|"
            + "colgroup|dd|details|dialog|dir|div|dl|dt|fieldset|figcaption|figure|footer|form|frame|frameset|"
            + "h[1-6]|head|header|hr|html|iframe|legend|li|link|main|menu|menuitem|nav|noframes|ol|optgroup|option|"
            + "p|param|search|section|summary|table|tbody|td|tfoot|th|thead|title|tr|track|ul";
    private static final Pattern[] HTML_OPEN = {
        null,
        Pattern.compile("<(?:script|pre|textarea|style)(?:[ \\t]|>|\\z)", Pattern.CASE_INSENSITIVE),
        Pattern.compile("<!--"),
        Pattern.compile("<\\?"),
        Pattern.compile("<![A-Za-z]"),
        Pattern.compile("<!\\[CDATA\\["),
        Pattern.compile("</?(?:" + BLOCK_TAGS + ")(?:[ \\t]|/?>|\\z)", Pattern.CASE_INSENSITIVE),
        Pattern.compile("(?:(?!<(?:pre|script|style|textarea)[ \\t\\n/>])" + InlineParser.OPEN_TAG + "|"
                + InlineParser.CLOSE_TAG + ")[ \\t]*\\z", Pattern.CASE_INSENSITIVE),
    };
    private static final Pattern[] HTML_CLOSE = {
        null,
        Pattern.compile("</(?:script|pre|textarea|style)>", Pattern.CASE_INSENSITIVE),
        Pattern.compile("-->"),
        Pattern.compile("\\?>"),
        Pattern.compile(">"),
        Pattern.compile("\\]\\]>"),
    };

    private final boolean sourcepos;
    final Map<String, String[]> refmap = new HashMap<>();
    private final InlineParser inlineParser = new InlineParser(refmap);

    private Node doc, tip, oldtip, lastMatchedContainer;
    private String line;
    private int lineNumber, offset, column, nextNonspace, nextNonspaceColumn, indent, lastLineLength;
    private int tbFailLine = -1, tbFailAt;
    private char tbFailChar;
    private boolean indented, blank, partiallyConsumedTab, allClosed;

    public Parser() { this(false); }

    public Parser(boolean sourcepos) { this.sourcepos = sourcepos; }

    /** Parses a whole document. */
    public Node parse(String input) {
        doc = new Node(Type.DOCUMENT, 1, 1);
        doc.content = new StringBuilder();
        tip = doc;
        refmap.clear();
        lineNumber = 0;
        tbFailLine = -1;
        lastLineLength = 0;
        offset = column = 0;
        lastMatchedContainer = doc;
        allClosed = true;

        int n = input.length();
        int start = 0, lines = 0;
        while (start < n) {
            int i = start;
            while (i < n && input.charAt(i) != '\n' && input.charAt(i) != '\r') i++;
            incorporateLine(input.substring(start, i));
            lines++;
            if (i < n && input.charAt(i) == '\r' && i + 1 < n && input.charAt(i + 1) == '\n') i++;
            start = i + 1;
        }
        if (n == 0) lines = 0;
        while (tip != null) finalize(tip, lines);
        processInlines();
        return doc;
    }

    // ---- line scanning helpers ---------------------------------------------------------------

    private int peek(int pos) { return pos < line.length() ? line.charAt(pos) : -1; }

    private int lookingAt(Pattern p, int from) {
        Matcher m = p.matcher(line);
        m.region(from, line.length());
        m.useTransparentBounds(true);
        return m.lookingAt() ? m.end() - from : -1;
    }

    private void findNextNonspace() {
        int i = offset, cols = column;
        int c = -1;
        while (i < line.length()) {
            c = line.charAt(i);
            if (c == ' ') { i++; cols++; }
            else if (c == '\t') { i++; cols += 4 - (cols % 4); }
            else break;
        }
        blank = i >= line.length();
        nextNonspace = i;
        nextNonspaceColumn = cols;
        indent = nextNonspaceColumn - column;
        indented = indent >= CODE_INDENT;
    }

    private void advanceNextNonspace() {
        offset = nextNonspace;
        column = nextNonspaceColumn;
        partiallyConsumedTab = false;
    }

    private void advanceOffset(int count, boolean columns) {
        while (count > 0 && offset < line.length()) {
            char c = line.charAt(offset);
            if (c == '\t') {
                int charsToTab = 4 - (column % 4);
                if (columns) {
                    partiallyConsumedTab = charsToTab > count;
                    int adv = Math.min(charsToTab, count);
                    column += adv;
                    offset += partiallyConsumedTab ? 0 : 1;
                    count -= adv;
                } else {
                    partiallyConsumedTab = false;
                    column += charsToTab;
                    offset++;
                    count--;
                }
            } else {
                partiallyConsumedTab = false;
                offset++;
                column++;
                count--;
            }
        }
    }

    private void addLine() {
        if (partiallyConsumedTab) {
            offset++;
            int charsToTab = 4 - (column % 4);
            for (int i = 0; i < charsToTab; i++) tip.content.append(' ');
        }
        tip.content.append(line, Math.min(offset, line.length()), line.length()).append('\n');
    }

    private Node addChild(Type type, int off) {
        while (!canContain(tip.type, type)) finalize(tip, lineNumber - 1);
        Node b = new Node(type, lineNumber, off + 1);
        b.content = new StringBuilder();
        tip.appendChild(b);
        tip = b;
        return b;
    }

    private void closeUnmatchedBlocks() {
        if (!allClosed) {
            while (oldtip != lastMatchedContainer) {
                Node parent = oldtip.parent;
                finalize(oldtip, lineNumber - 1);
                oldtip = parent;
            }
            allClosed = true;
        }
    }

    // ---- per-block-type behaviour -------------------------------------------------------------

    private static boolean canContain(Type parent, Type child) {
        switch (parent) {
            case DOCUMENT: case BLOCK_QUOTE: case ITEM: return child != Type.ITEM;
            case LIST: return child == Type.ITEM;
            default: return false;
        }
    }

    private static boolean acceptsLines(Type t) {
        return t == Type.PARAGRAPH || t == Type.CODE_BLOCK || t == Type.HTML_BLOCK;
    }

    /** 0 = matched, 1 = not matched, 2 = matched and line consumed. */
    private int continueBlock(Node c) {
        switch (c.type) {
            case DOCUMENT: case LIST:
                return 0;
            case BLOCK_QUOTE:
                if (!indented && peek(nextNonspace) == '>') {
                    advanceNextNonspace();
                    advanceOffset(1, false);
                    if (Text.isSpaceOrTab(peek(offset))) advanceOffset(1, true);
                    return 0;
                }
                return 1;
            case ITEM:
                if (blank) {
                    if (c.firstChild == null) return 1; // blank line after empty list item
                    advanceNextNonspace();
                } else if (indent >= c.listData.markerOffset + c.listData.padding) {
                    advanceOffset(c.listData.markerOffset + c.listData.padding, true);
                } else {
                    return 1;
                }
                return 0;
            case HEADING: case THEMATIC_BREAK:
                return 1;
            case CODE_BLOCK:
                if (c.fenced) {
                    int len = indent <= 3 && peek(nextNonspace) == c.fenceChar ? lookingAt(CLOSING_FENCE, nextNonspace) : -1;
                    if (len >= c.fenceLength) {
                        lastLineLength = offset + indent + len;
                        finalize(c, lineNumber);
                        return 2;
                    }
                    int i = c.fenceOffset;
                    while (i > 0 && Text.isSpaceOrTab(peek(offset))) {
                        advanceOffset(1, true);
                        i--;
                    }
                } else {
                    if (indent >= CODE_INDENT) advanceOffset(CODE_INDENT, true);
                    else if (blank) advanceNextNonspace();
                    else return 1;
                }
                return 0;
            case HTML_BLOCK:
                return blank && (c.htmlBlockType == 6 || c.htmlBlockType == 7) ? 1 : 0;
            case PARAGRAPH:
                return blank ? 1 : 0;
            default:
                throw new IllegalStateException(c.type.toString());
        }
    }

    private void finalize(Node b, int lineNo) {
        Node above = b.parent;
        b.open = false;
        b.endLine = lineNo;
        b.endCol = lastLineLength;
        switch (b.type) {
            case PARAGRAPH: {
                String s = b.content.toString();
                String rest = stripReferenceDefinitions(s);
                for (int i = 0, k = s.length() - rest.length(); i < k; i++) {
                    if (s.charAt(i) == '\n') b.startLine++; // the paragraph now starts after the definitions
                }
                s = rest;
                b.literal = s;
                if (isBlank(s)) b.unlink(); // only reference definitions remained
                break;
            }
            case CODE_BLOCK: {
                String s = b.content.toString();
                if (b.fenced) {
                    int nl = s.indexOf('\n');
                    String first = nl < 0 ? s : s.substring(0, nl);
                    b.info = Text.unescape(trimSpaceTab(first));
                    b.literal = nl < 0 ? "" : s.substring(nl + 1);
                } else {
                    String[] lines = s.split("\n", -1);
                    int k = lines.length;
                    while (k > 0 && lines[k - 1].chars().allMatch(ch -> ch == ' ' || ch == '\t')) k--;
                    StringBuilder sb = new StringBuilder();
                    for (int i = 0; i < k; i++) sb.append(lines[i]).append('\n');
                    b.literal = sb.toString();
                    b.endLine = b.startLine + Math.max(k, 1) - 1;
                    b.endCol = b.startCol + (k > 0 ? lines[k - 1].length() : 0) - 1;
                }
                break;
            }
            case HTML_BLOCK:
                String h = b.content.toString(); // drop the final line ending only: trailing blank lines are content
                b.literal = h.endsWith("\n") ? h.substring(0, h.length() - 1) : h;
                break;
            case LIST: {
                outer:
                for (Node item = b.firstChild; item != null; item = item.next) {
                    if (item.next != null && endsWithBlankLine(item)) { b.listData.tight = false; break; }
                    for (Node sub = item.firstChild; sub != null; sub = sub.next) {
                        if (endsWithBlankLine(sub) && (item.next != null || sub.next != null)) {
                            b.listData.tight = false;
                            break outer;
                        }
                    }
                }
                b.endLine = b.lastChild.endLine;
                b.endCol = b.lastChild.endCol;
                break;
            }
            case ITEM:
                if (b.lastChild != null) {
                    b.endLine = b.lastChild.endLine;
                    b.endCol = b.lastChild.endCol;
                } else {
                    b.endLine = b.startLine;
                    b.endCol = b.listData.markerOffset + b.listData.padding;
                }
                break;
            default:
                break;
        }
        if (b.type != Type.PARAGRAPH && b.type != Type.HEADING) b.content = null;
        tip = above;
    }

    private String stripReferenceDefinitions(String s) {
        int p = 0, e;
        while (p < s.length() && s.charAt(p) == '[' && (e = inlineParser.parseReference(s, p)) > 0) p = e;
        return p == 0 ? s : s.substring(p);
    }

    /** Hand-rolled (a regex group loop recurses per repetition and overflows on 100k-char lines). */
    private boolean isThematicBreak(int from) {
        char m = line.charAt(from);
        // A failed scan from p stopped at a foreign char q; any later scan from [p, q] would stop there too.
        // Without this memo "- - - ... - a" (a 100k-deep list on one line) rescans the line per item.
        if (tbFailLine == lineNumber && tbFailChar == m && from <= tbFailAt) return false;
        int count = 0;
        for (int i = from; i < line.length(); i++) {
            char c = line.charAt(i);
            if (c == m) count++;
            else if (c != ' ' && c != '\t') {
                tbFailLine = lineNumber;
                tbFailChar = m;
                tbFailAt = i;
                return false;
            }
        }
        return count >= 3;
    }

    /** Spec blankness: only spaces, tabs and line endings (String.isBlank would also accept U+2028 etc.). */
    private static boolean isBlank(String s) {
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c != ' ' && c != '\t' && c != '\n') return false;
        }
        return true;
    }

    private static String trimSpaceTab(String s) {
        int a = 0, b = s.length();
        while (a < b && Text.isSpaceOrTab(s.charAt(a))) a++;
        while (b > a && Text.isSpaceOrTab(s.charAt(b - 1))) b--;
        return s.substring(a, b);
    }

    private static boolean endsWithBlankLine(Node b) {
        return b.next != null && b.endLine != b.next.startLine - 1;
    }

    // ---- block starts --------------------------------------------------------------------------

    /** 0 = no match, 1 = matched container, 2 = matched leaf. */
    private int tryStarts(Node container) {
        int c = peek(nextNonspace);
        // block quote
        if (!indented && c == '>') {
            advanceNextNonspace();
            advanceOffset(1, false);
            if (Text.isSpaceOrTab(peek(offset))) advanceOffset(1, true);
            closeUnmatchedBlocks();
            addChild(Type.BLOCK_QUOTE, nextNonspace);
            return 1;
        }
        // ATX heading
        int len;
        if (!indented && c == '#' && (len = lookingAt(ATX, nextNonspace)) >= 0) {
            advanceNextNonspace();
            advanceOffset(len, false);
            closeUnmatchedBlocks();
            Node h = addChild(Type.HEADING, nextNonspace);
            int hashes = 0;
            while (hashes < len && line.charAt(nextNonspace + hashes) == '#') hashes++;
            h.level = hashes;
            String rest = line.substring(Math.min(offset, line.length()));
            rest = ATX_TRAIL_ONLY.matcher(rest).replaceFirst("");
            rest = ATX_TRAIL.matcher(rest).replaceFirst("");
            h.content.append(rest);
            advanceOffset(line.length() - offset, false);
            return 2;
        }
        // fenced code
        if (!indented && (c == '`' || c == '~') && (len = lookingAt(CODE_FENCE, nextNonspace)) >= 0) {
            closeUnmatchedBlocks();
            Node f = addChild(Type.CODE_BLOCK, nextNonspace);
            f.fenced = true;
            f.fenceLength = len;
            f.fenceChar = (char) c;
            f.fenceOffset = indent;
            advanceNextNonspace();
            advanceOffset(len, false);
            return 2;
        }
        // HTML block
        if (!indented && c == '<') {
            for (int t = 1; t <= 7; t++) {
                if (lookingAt(HTML_OPEN[t], nextNonspace) >= 0
                        && (t < 7 || (container.type != Type.PARAGRAPH
                            && !(!allClosed && !blank && tip.type == Type.PARAGRAPH)))) {
                    closeUnmatchedBlocks();
                    Node h = addChild(Type.HTML_BLOCK, offset);
                    h.htmlBlockType = t;
                    return 2;
                }
            }
        }
        // setext heading underline
        if (!indented && container.type == Type.PARAGRAPH && (c == '=' || c == '-')
                && lookingAt(SETEXT, nextNonspace) >= 0) {
            closeUnmatchedBlocks();
            String s = container.content.toString();
            s = stripReferenceDefinitions(s);
            if (!s.isEmpty()) {
                Node h = new Node(Type.HEADING, container.startLine, container.startCol);
                h.level = c == '=' ? 1 : 2;
                h.content = new StringBuilder(s);
                container.insertAfter(h);
                container.unlink();
                tip = h;
                advanceOffset(line.length() - offset, false);
                return 2;
            }
            container.content.setLength(0); // every line was a link reference definition
            container.content.append(s);
        }
        // thematic break
        if (!indented && (c == '*' || c == '_' || c == '-') && isThematicBreak(nextNonspace)) {
            closeUnmatchedBlocks();
            addChild(Type.THEMATIC_BREAK, nextNonspace);
            advanceOffset(line.length() - offset, false);
            return 2;
        }
        // list item
        Node.ListData data;
        if ((!indented || container.type == Type.LIST) && (data = parseListMarker(container)) != null) {
            closeUnmatchedBlocks();
            if (tip.type != Type.LIST || !tip.listData.matches(data)) {
                Node list = addChild(Type.LIST, nextNonspace);
                list.listData = data;
            }
            Node item = addChild(Type.ITEM, nextNonspace);
            item.listData = data;
            return 1;
        }
        // indented code
        if (indented && tip.type != Type.PARAGRAPH && !blank) {
            advanceOffset(CODE_INDENT, true);
            closeUnmatchedBlocks();
            addChild(Type.CODE_BLOCK, offset);
            return 2;
        }
        return 0;
    }

    private Node.ListData parseListMarker(Node container) {
        if (indent >= 4) return null;
        int c = peek(nextNonspace);
        Node.ListData d = new Node.ListData();
        d.markerOffset = indent;
        int markerLen;
        if (c == '*' || c == '+' || c == '-') {
            d.bulletChar = (char) c;
            markerLen = 1;
        } else if (c >= '0' && c <= '9') {
            Matcher m = ORDERED.matcher(line);
            m.region(nextNonspace, line.length());
            if (!m.lookingAt()) return null;
            int start = Integer.parseInt(m.group(1));
            if (container.type == Type.PARAGRAPH && start != 1) return null;
            d.ordered = true;
            d.start = start;
            d.delimiter = m.group(2).charAt(0);
            markerLen = m.end() - nextNonspace;
        } else {
            return null;
        }
        int after = peek(nextNonspace + markerLen);
        if (!(after == -1 || after == '\t' || after == ' ')) return null;
        if (container.type == Type.PARAGRAPH) {
            boolean nonBlank = false;
            for (int i = nextNonspace + markerLen; i < line.length(); i++) {
                char ch = line.charAt(i);
                if (ch != ' ' && ch != '\t') { nonBlank = true; break; }
            }
            if (!nonBlank) return null;
        }
        advanceNextNonspace();
        advanceOffset(markerLen, true);
        int spacesStartCol = column, spacesStartOffset = offset;
        boolean spacesStartPartial = partiallyConsumedTab;
        int nc;
        do {
            advanceOffset(1, true);
            nc = peek(offset);
        } while (column - spacesStartCol < 5 && Text.isSpaceOrTab(nc));
        boolean blankItem = peek(offset) == -1;
        int spacesAfter = column - spacesStartCol;
        if (spacesAfter >= 5 || spacesAfter < 1 || blankItem) {
            d.padding = markerLen + 1;
            column = spacesStartCol;
            offset = spacesStartOffset;
            partiallyConsumedTab = spacesStartPartial;
            if (Text.isSpaceOrTab(peek(offset))) advanceOffset(1, true);
        } else {
            d.padding = markerLen + spacesAfter;
        }
        return d;
    }

    // ---- the main per-line routine ---------------------------------------------------------------

    private static boolean maybeSpecial(int c) {
        return c == '#' || c == '`' || c == '~' || c == '*' || c == '+' || c == '_' || c == '=' || c == '<'
                || c == '>' || c == '-' || (c >= '0' && c <= '9');
    }

    private void incorporateLine(String ln) {
        boolean allMatched = true;
        Node container = doc;
        oldtip = tip;
        offset = 0;
        column = 0;
        blank = false;
        partiallyConsumedTab = false;
        lineNumber++;
        if (ln.indexOf('\0') >= 0) ln = ln.replace('\0', '\uFFFD');
        line = ln;

        Node last;
        while ((last = container.lastChild) != null && last.open) {
            container = last;
            findNextNonspace();
            int r = continueBlock(container);
            if (r == 2) {
                lastLineLength = ln.length();
                return;
            }
            if (r == 1) {
                allMatched = false;
                container = container.parent;
                break;
            }
        }

        allClosed = container == oldtip;
        lastMatchedContainer = container;

        boolean matchedLeaf = container.type != Type.PARAGRAPH && acceptsLines(container.type);
        while (!matchedLeaf) {
            findNextNonspace();
            if (!indented && !maybeSpecial(peek(nextNonspace))) {
                advanceNextNonspace();
                break;
            }
            int r = tryStarts(container);
            if (r == 0) {
                advanceNextNonspace();
                break;
            }
            container = tip;
            if (r == 2) matchedLeaf = true;
        }

        if (!allClosed && !blank && tip.type == Type.PARAGRAPH) {
            addLine(); // lazy paragraph continuation
        } else {
            closeUnmatchedBlocks();
            Type t = container.type;
            if (acceptsLines(t)) {
                addLine();
                if (t == Type.HTML_BLOCK && container.htmlBlockType >= 1 && container.htmlBlockType <= 5) {
                    Matcher m = HTML_CLOSE[container.htmlBlockType].matcher(line);
                    m.region(Math.min(offset, line.length()), line.length());
                    if (m.find()) {
                        lastLineLength = ln.length();
                        finalize(container, lineNumber);
                    }
                }
            } else if (offset < ln.length() && !blank) {
                addChild(Type.PARAGRAPH, offset);
                advanceNextNonspace();
                addLine();
            }
        }
        lastLineLength = ln.length();
    }

    private void processInlines() {
        Node.Walker w = new Node.Walker(doc);
        while (w.next()) {
            Node n = w.node;
            if (!w.isEntering && (n.type == Type.PARAGRAPH || n.type == Type.HEADING)) {
                String s = n.type == Type.PARAGRAPH && n.literal != null ? n.literal : n.content.toString();
                n.content = null;
                n.literal = null;
                inlineParser.parse(n, s);
            }
        }
    }

    boolean sourcepos() { return sourcepos; }
}
