package quire;

/** A node of the CommonMark AST: a doubly linked tree, like commonmark.js / cmark. */
public final class Node {
    public enum Type {
        DOCUMENT, BLOCK_QUOTE, LIST, ITEM, PARAGRAPH, HEADING, THEMATIC_BREAK, CODE_BLOCK, HTML_BLOCK,
        TEXT, SOFTBREAK, LINEBREAK, EMPH, STRONG, CODE, HTML_INLINE, LINK, IMAGE;

        public boolean isContainer() {
            switch (this) {
                case DOCUMENT: case BLOCK_QUOTE: case LIST: case ITEM: case PARAGRAPH: case HEADING:
                case EMPH: case STRONG: case LINK: case IMAGE:
                    return true;
                default:
                    return false;
            }
        }

        public boolean isBlock() { return ordinal() <= HTML_BLOCK.ordinal(); }
    }

    /** Data shared by LIST and ITEM nodes. */
    public static final class ListData {
        public boolean ordered;
        public boolean tight = true;
        public char bulletChar;   // '-', '+', '*'
        public int start;          // ordered lists only
        public char delimiter;     // '.' or ')'
        int padding;
        int markerOffset;

        boolean matches(ListData o) {
            return ordered == o.ordered && delimiter == o.delimiter && bulletChar == o.bulletChar;
        }
    }

    public final Type type;
    Node parent, firstChild, lastChild, prev, next;

    /** Source position: 1-based line and column of first and last character. */
    int startLine, startCol, endLine, endCol;

    // block-parsing state
    boolean open = true;
    boolean lastLineBlank;
    StringBuilder content = null;

    // payload
    String literal;           // TEXT, CODE, HTML_*, CODE_BLOCK
    String destination, title; // LINK, IMAGE
    String info;              // CODE_BLOCK (fenced)
    int level;                // HEADING
    ListData listData;        // LIST, ITEM
    boolean fenced;           // CODE_BLOCK
    char fenceChar;
    int fenceLength, fenceOffset;
    int htmlBlockType;        // HTML_BLOCK

    Node(Type type) { this.type = type; }

    Node(Type type, int line, int col) {
        this.type = type;
        this.startLine = line;
        this.startCol = col;
    }

    static Node text(String s) {
        Node n = new Node(Type.TEXT);
        n.literal = s;
        return n;
    }

    // --- public read-only accessors -----------------------------------------------------------
    public Node parent() { return parent; }
    public Node firstChild() { return firstChild; }
    public Node lastChild() { return lastChild; }
    public Node next() { return next; }
    public Node prev() { return prev; }
    public String literal() { return literal; }
    public String destination() { return destination; }
    public String title() { return title; }
    public String info() { return info; }
    public int level() { return level; }
    public ListData listData() { return listData; }
    public String sourcepos() { return startLine + ":" + startCol + "-" + endLine + ":" + endCol; }

    // --- tree surgery ----------------------------------------------------------------------------
    void appendChild(Node child) {
        child.unlink();
        child.parent = this;
        if (lastChild != null) {
            lastChild.next = child;
            child.prev = lastChild;
            lastChild = child;
        } else {
            firstChild = lastChild = child;
        }
    }

    void insertAfter(Node sibling) {
        sibling.unlink();
        sibling.next = next;
        if (sibling.next != null) sibling.next.prev = sibling;
        sibling.prev = this;
        next = sibling;
        sibling.parent = parent;
        if (sibling.next == null) parent.lastChild = sibling;
    }

    void unlink() {
        if (prev != null) prev.next = next;
        else if (parent != null) parent.firstChild = next;
        if (next != null) next.prev = prev;
        else if (parent != null) parent.lastChild = prev;
        parent = next = prev = null;
    }

    /** Iterative pre/post-order walker; avoids recursion so 100k-deep nesting cannot overflow the stack. */
    public static final class Walker {
        private final Node root;
        private Node current;
        private boolean entering = true;
        public Node node;
        public boolean isEntering;

        public Walker(Node root) { this.root = root; this.current = root; }

        public boolean next() {
            Node cur = current;
            if (cur == null) return false;
            boolean ent = entering;
            node = cur;
            isEntering = ent;
            if (ent && cur.type.isContainer()) {
                if (cur.firstChild != null) {
                    current = cur.firstChild;
                    entering = true;
                } else {
                    entering = false;
                }
            } else if (cur == root) {
                current = null;
            } else if (cur.next == null) {
                current = cur.parent;
                entering = false;
            } else {
                current = cur.next;
                entering = true;
            }
            return true;
        }
    }
}
