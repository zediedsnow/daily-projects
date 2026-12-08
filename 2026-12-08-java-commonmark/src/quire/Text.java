package quire;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Character classes, entity decoding, backslash unescaping, URI and label normalization. */
final class Text {
    private Text() {}

    static final Pattern ENTITY = Pattern.compile(
            "&(?:#[xX][0-9a-fA-F]{1,6}|#[0-9]{1,7}|[A-Za-z][A-Za-z0-9]{1,31});");
    private static final Pattern ESC_OR_ENTITY = Pattern.compile(
            "\\\\[!\"#$%&'()*+,./:;<=>?@\\[\\\\\\]^_`{|}~-]|" + ENTITY.pattern());

    private static final Map<String, String> ENTITIES = loadEntities();

    private static Map<String, String> loadEntities() {
        Map<String, String> m = new HashMap<>(4096);
        try (InputStream in = Text.class.getResourceAsStream("entities.txt")) {
            if (in == null) throw new IllegalStateException("entities.txt missing from classpath");
            BufferedReader r = new BufferedReader(new InputStreamReader(in, StandardCharsets.UTF_8));
            String line;
            while ((line = r.readLine()) != null) {
                int tab = line.indexOf('\t');
                StringBuilder sb = new StringBuilder();
                for (String hex : line.substring(tab + 1).split(" ")) sb.appendCodePoint(Integer.parseInt(hex, 16));
                m.put(line.substring(0, tab), sb.toString());
            }
        } catch (IOException e) {
            throw new IllegalStateException(e);
        }
        return m;
    }

    static boolean isAsciiPunct(int c) {
        return (c >= '!' && c <= '/') || (c >= ':' && c <= '@') || (c >= '[' && c <= '`') || (c >= '{' && c <= '~');
    }

    /** Unicode punctuation character per spec 0.31: general category P* or S*. */
    static boolean isPunct(int cp) {
        if (cp < 128) return isAsciiPunct(cp);
        switch (Character.getType(cp)) {
            case Character.CONNECTOR_PUNCTUATION: case Character.DASH_PUNCTUATION:
            case Character.START_PUNCTUATION: case Character.END_PUNCTUATION:
            case Character.INITIAL_QUOTE_PUNCTUATION: case Character.FINAL_QUOTE_PUNCTUATION:
            case Character.OTHER_PUNCTUATION: case Character.MATH_SYMBOL:
            case Character.CURRENCY_SYMBOL: case Character.MODIFIER_SYMBOL: case Character.OTHER_SYMBOL:
                return true;
            default:
                return false;
        }
    }

    /** Unicode whitespace character per spec: Zs, tab, LF, FF, CR. */
    static boolean isUnicodeWhitespace(int cp) {
        return cp == '\t' || cp == '\n' || cp == '\f' || cp == '\r' || Character.getType(cp) == Character.SPACE_SEPARATOR;
    }

    static boolean isSpaceOrTab(int c) { return c == ' ' || c == '\t'; }

    /** Decodes one entity reference (including '&' and ';'); returns null if it is not a known entity. */
    static String decodeEntity(String ent) {
        if (ent.charAt(1) == '#') {
            int cp;
            boolean hex = ent.charAt(2) == 'x' || ent.charAt(2) == 'X';
            String digits = ent.substring(hex ? 3 : 2, ent.length() - 1);
            long v = Long.parseLong(digits, hex ? 16 : 10);
            cp = (v == 0 || v > 0x10FFFF || (v >= 0xD800 && v <= 0xDFFF)) ? 0xFFFD : (int) v;
            return new String(Character.toChars(cp));
        }
        return ENTITIES.get(ent.substring(1, ent.length() - 1));
    }

    /** Replaces backslash escapes and entity references with the characters they stand for. */
    static String unescape(String s) {
        if (s.indexOf('\\') < 0 && s.indexOf('&') < 0) return s;
        Matcher m = ESC_OR_ENTITY.matcher(s);
        StringBuilder sb = new StringBuilder(s.length());
        int last = 0;
        while (m.find()) {
            sb.append(s, last, m.start());
            String g = m.group();
            if (g.charAt(0) == '\\') {
                sb.append(g.charAt(1));
            } else {
                String d = decodeEntity(g);
                sb.append(d != null ? d : g);
            }
            last = m.end();
        }
        sb.append(s, last, s.length());
        return sb.toString();
    }

    private static final String URI_SAFE = ";/?:@&=+$,-_.!~*'()#";
    private static final char[] HEX = "0123456789ABCDEF".toCharArray();

    private static boolean isHex(char c) {
        return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
    }

    /** Percent-encodes a link destination the way the reference implementations do (mdurl.encode). */
    static String normalizeUri(String s) {
        StringBuilder sb = new StringBuilder(s.length() + 16);
        int n = s.length();
        for (int i = 0; i < n; i++) {
            char c = s.charAt(i);
            if (c == '%' && i + 2 < n &&isHex(s.charAt(i + 1)) && isHex(s.charAt(i + 2))) {
                sb.append(s, i, i + 3);
                i += 2;
            } else if (c < 128 && (Character.isLetterOrDigit(c) || URI_SAFE.indexOf(c) >= 0)) {
                sb.append(c);
            } else {
                int cp;
                if (Character.isHighSurrogate(c) && i + 1 < n && Character.isLowSurrogate(s.charAt(i + 1))) {
                    cp = Character.toCodePoint(c, s.charAt(++i));
                } else if (Character.isSurrogate(c)) {
                    cp = 0xFFFD;
                } else {
                    cp = c;
                }
                for (byte b : new String(Character.toChars(cp)).getBytes(StandardCharsets.UTF_8)) {
                    sb.append('%').append(HEX[(b >> 4) & 15]).append(HEX[b & 15]);
                }
            }
        }
        return sb.toString();
    }

    /** Link label matching: strip brackets, trim, collapse whitespace, Unicode case fold. */
    static String normalizeLabel(String raw) {
        String inner = raw.substring(1, raw.length() - 1);
        StringBuilder sb = new StringBuilder(inner.length());
        boolean pendingSpace = false;
        for (int i = 0; i < inner.length(); i++) {
            char c = inner.charAt(i);
            if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
                pendingSpace = sb.length() > 0;
            } else {
                if (pendingSpace) sb.append(' ');
                pendingSpace = false;
                sb.append(c);
            }
        }
        return sb.toString().toLowerCase(Locale.ROOT).toUpperCase(Locale.ROOT);
    }

    static void escapeHtml(StringBuilder out, String s) {
        for (int i = 0, n = s.length(); i < n; i++) {
            char c = s.charAt(i);
            switch (c) {
                case '&': out.append("&amp;"); break;
                case '<': out.append("&lt;"); break;
                case '>': out.append("&gt;"); break;
                case '"': out.append("&quot;"); break;
                default: out.append(c);
            }
        }
    }

    static String escapeHtml(String s) {
        StringBuilder sb = new StringBuilder(s.length() + 8);
        escapeHtml(sb, s);
        return sb.toString();
    }
}
