package quire;

import quire.Node.Type;

/** Renders the AST to HTML byte-for-byte in the format the spec's examples use. */
public final class HtmlRenderer {
    private final boolean sourcepos;
    private StringBuilder out;
    private boolean lastWasNewline; // commonmark.js compares the whole last write to "\n"
    private int disableTags;

    public HtmlRenderer() { this(false); }

    public HtmlRenderer(boolean sourcepos) { this.sourcepos = sourcepos; }

    public String render(Node root) {
        out = new StringBuilder(1024);
        lastWasNewline = true;
        disableTags = 0;
        Node.Walker w = new Node.Walker(root);
        while (w.next()) visit(w.node, w.isEntering);
        return out.toString();
    }

    private void lit(String s) {
        if (s.isEmpty()) { lastWasNewline = false; return; }
        out.append(s);
        lastWasNewline = s.equals("\n");
    }

    private void text(String s) {
        if (s.isEmpty()) { lastWasNewline = false; return; }
        Text.escapeHtml(out, s);
        lastWasNewline = s.equals("\n");
    }

    private void cr() {
        if (!lastWasNewline) lit("\n");
    }

    private void tag(String name, Node n, String attrs, boolean selfClosing) {
        if (disableTags > 0) return;
        out.append('<').append(name);
        if (sourcepos && n != null && n.type.isBlock()) out.append(" data-sourcepos=\"").append(n.sourcepos()).append('"');
        if (attrs != null) out.append(attrs);
        if (selfClosing) out.append(" /");
        out.append('>');
        lastWasNewline = false;
    }

    private void tag(String name) { tag(name, null, null, false); }

    /** Words of the info string are split on the whitespace set the reference renderer uses (JS \\s). */
    private static boolean isInfoSeparator(char c) {
        return c == ' ' || (c >= '\t' && c <= '\r') || c == '\u00a0' || c == '\u1680' || (c >= '\u2000' && c <= '\u200a')
                || c == '\u2028' || c == '\u2029' || c == '\u202f' || c == '\u205f' || c == '\u3000' || c == '\ufeff';
    }

    private void visit(Node n, boolean entering) {
        switch (n.type) {
            case DOCUMENT:
                break;
            case TEXT:
                text(n.literal);
                break;
            case SOFTBREAK:
                lit("\n");
                break;
            case LINEBREAK:
                tag("br", null, null, true);
                cr();
                break;
            case EMPH:
                tag(entering ? "em" : "/em");
                break;
            case STRONG:
                tag(entering ? "strong" : "/strong");
                break;
            case CODE:
                tag("code");
                text(n.literal);
                tag("/code");
                break;
            case HTML_INLINE:
                lit(n.literal);
                break;
            case LINK:
                if (entering) {
                    String attrs = " href=\"" + Text.escapeHtml(n.destination) + "\""
                            + (n.title.isEmpty() ? "" : " title=\"" + Text.escapeHtml(n.title) + "\"");
                    tag("a", null, attrs, false);
                } else {
                    tag("/a");
                }
                break;
            case IMAGE:
                if (entering) {
                    if (disableTags == 0) lit("<img src=\"" + Text.escapeHtml(n.destination) + "\" alt=\"");
                    disableTags++;
                } else {
                    disableTags--;
                    if (disableTags == 0) {
                        if (!n.title.isEmpty()) lit("\" title=\"" + Text.escapeHtml(n.title));
                        lit("\" />");
                    }
                }
                break;
            case PARAGRAPH: {
                Node gp = n.parent == null ? null : n.parent.parent;
                if (gp != null && gp.type == Type.LIST && gp.listData.tight) break;
                if (entering) {
                    cr();
                    tag("p", n, null, false);
                } else {
                    tag("/p");
                    cr();
                }
                break;
            }
            case HEADING:
                if (entering) {
                    cr();
                    tag("h" + n.level, n, null, false);
                } else {
                    tag("/h" + n.level);
                    cr();
                }
                break;
            case CODE_BLOCK: {
                String attrs = null;
                if (n.info != null && !n.info.isEmpty()) {
                    int sp = 0;
                    while (sp < n.info.length() && !isInfoSeparator(n.info.charAt(sp))) sp++;
                    String lang = n.info.substring(0, sp);
                    if (!lang.isEmpty()) attrs = " class=\"language-" + Text.escapeHtml(lang) + "\"";
                }
                cr();
                tag("pre");
                tag("code", n, attrs, false); // the reference renderer puts data-sourcepos on <code>
                text(n.literal);
                tag("/code");
                tag("/pre");
                cr();
                break;
            }
            case HTML_BLOCK:
                cr();
                lit(n.literal);
                cr();
                break;
            case THEMATIC_BREAK:
                cr();
                tag("hr", n, null, true);
                cr();
                break;
            case BLOCK_QUOTE:
                if (entering) {
                    cr();
                    tag("blockquote", n, null, false);
                    cr();
                } else {
                    cr();
                    tag("/blockquote");
                    cr();
                }
                break;
            case LIST: {
                String name = n.listData.ordered ? "ol" : "ul";
                if (entering) {
                    String attrs = n.listData.ordered && n.listData.start != 1 ? " start=\"" + n.listData.start + "\"" : null;
                    cr();
                    tag(name, n, attrs, false);
                    cr();
                } else {
                    cr();
                    tag("/" + name);
                    cr();
                }
                break;
            }
            case ITEM:
                if (entering) {
                    tag("li", n, null, false);
                } else {
                    tag("/li");
                    cr();
                }
                break;
            default:
                throw new IllegalStateException(n.type.toString());
        }
    }
}
