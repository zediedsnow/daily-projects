// birch: a from-scratch bzip2.  Command-line front end.
#include <chrono>
#include <cstdio>
#include <cstring>
#include <string>
#include <thread>
#include <vector>
#include <sys/stat.h>
#include <unistd.h>
#include "decoder.hpp"
#include "encoder.hpp"

using namespace birch;

static const char* USAGE =
    "birch - bzip2 from scratch (byte-compatible with bzip2 1.0.8)\n"
    "\n"
    "usage: birch [options] [files...]      (no files: stdin -> stdout)\n"
    "  -z, --compress     compress (default)\n"
    "  -d, --decompress   decompress (concatenated streams are fine)\n"
    "  -t, --test         check integrity, write nothing\n"
    "  -c, --stdout       write to standard output\n"
    "  -k, --keep         keep input files\n"
    "  -f, --force        overwrite existing output files\n"
    "  -1 .. -9           block size 100k .. 900k (default -9)\n"
    "  -u, --ultra        search harder: smaller files, still plain bzip2 format\n"
    "  -p N, --threads N  worker threads (default: all cores)\n"
    "  -v, --verbose      print ratios and timing to stderr\n"
    "  -h, --help\n";

static bool readAll(FILE* f, std::vector<uint8_t>& buf) {
    uint8_t tmp[1 << 16];
    size_t r;
    while ((r = fread(tmp, 1, sizeof tmp, f)) > 0) buf.insert(buf.end(), tmp, tmp + r);
    return !ferror(f);
}

struct Opts {
    enum { Z, D, T } op = Z;
    bool toStdout = false, keep = false, force = false, verbose = false;
    int level = 9, threads = 0;
    Mode mode = Mode::Exact;
};

static int processStream(FILE* in, FILE* out, const Opts& o, const std::string& name) {
    auto t0 = std::chrono::steady_clock::now();
    uint64_t inBytes = 0, outBytes = 0;
    auto sink = [&](const uint8_t* p, size_t n) {
        outBytes += n;
        if (out && fwrite(p, 1, n, out) != n) { perror("birch: write"); exit(1); }
    };
    if (o.op == Opts::Z) {
        CompressOptions co{o.level, o.mode, o.threads};
        Compressor c(co, sink);
        std::vector<uint8_t> buf(1 << 20);
        size_t r;
        while ((r = fread(buf.data(), 1, buf.size(), in)) > 0) { inBytes += r; c.write(buf.data(), r); }
        if (ferror(in)) { fprintf(stderr, "birch: %s: read error\n", name.c_str()); return 1; }
        c.finish();
    } else {
        std::vector<uint8_t> data;
        if (!readAll(in, data)) { fprintf(stderr, "birch: %s: read error\n", name.c_str()); return 1; }
        inBytes = data.size();
        Decompressor d(o.threads);
        DecompressResult R = d.run(data.data(), data.size(), sink);
        if (!R.ok) {
            fprintf(stderr, "birch: %s: data integrity error: %s\n", name.c_str(), R.err.c_str());
            return 2;
        }
        if (R.trailingGarbage) fprintf(stderr, "birch: %s: trailing garbage after EOF ignored\n", name.c_str());
        if (o.op == Opts::T && o.verbose) fprintf(stderr, "  %s: ok\n", name.c_str());
    }
    if (o.verbose) {
        double s = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
        uint64_t raw = o.op == Opts::Z ? inBytes : outBytes, packed = o.op == Opts::Z ? outBytes : inBytes;
        fprintf(stderr, "  %s: %llu -> %llu bytes, %.3f bits/byte, %.2f s, %.1f MB/s\n", name.c_str(),
                (unsigned long long)inBytes, (unsigned long long)outBytes,
                raw ? 8.0 * double(packed) / double(raw) : 0.0, s, s > 0 ? double(raw) / 1e6 / s : 0.0);
    }
    return 0;
}

int main(int argc, char** argv) {
    Opts o;
    std::vector<std::string> files;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        auto needArg = [&]() -> std::string {
            if (i + 1 >= argc) { fprintf(stderr, "birch: %s needs an argument\n", a.c_str()); exit(1); }
            return argv[++i];
        };
        if (a == "--") { for (i++; i < argc; i++) files.push_back(argv[i]); break; }
        if (a == "--compress") o.op = Opts::Z;
        else if (a == "--decompress") o.op = Opts::D;
        else if (a == "--test") o.op = Opts::T;
        else if (a == "--stdout") o.toStdout = true;
        else if (a == "--keep") o.keep = true;
        else if (a == "--force") o.force = true;
        else if (a == "--ultra") o.mode = Mode::Ultra;
        else if (a == "--verbose") o.verbose = true;
        else if (a == "--threads") o.threads = std::stoi(needArg());
        else if (a == "--help") { fputs(USAGE, stdout); return 0; }
        else if (a.size() > 1 && a[0] == '-' && a[1] != '-') {
            for (size_t k = 1; k < a.size(); k++) {
                char c = a[k];
                if (c == 'z') o.op = Opts::Z;
                else if (c == 'd') o.op = Opts::D;
                else if (c == 't') o.op = Opts::T;
                else if (c == 'c') o.toStdout = true;
                else if (c == 'k') o.keep = true;
                else if (c == 'f') o.force = true;
                else if (c == 'u') o.mode = Mode::Ultra;
                else if (c == 'v') o.verbose = true;
                else if (c == 'h') { fputs(USAGE, stdout); return 0; }
                else if (c >= '1' && c <= '9') o.level = c - '0';
                else if (c == 'p') {
                    std::string v = a.substr(k + 1);
                    o.threads = std::stoi(v.empty() ? needArg() : v);
                    break;
                } else { fprintf(stderr, "birch: unknown option -%c\n%s", c, USAGE); return 1; }
            }
        } else if (a.size() > 2 && a[0] == '-') { fprintf(stderr, "birch: unknown option %s\n", a.c_str()); return 1; }
        else files.push_back(a);
    }
    if (o.threads <= 0) o.threads = std::max(1u, std::thread::hardware_concurrency());

    if (files.empty()) {
        if (o.op == Opts::Z && isatty(1) && !o.force) { fprintf(stderr, "birch: refusing to write compressed data to a terminal\n"); return 1; }
        return processStream(stdin, o.op == Opts::T ? nullptr : stdout, o, "(stdin)");
    }
    int rc = 0;
    for (const std::string& f : files) {
        FILE* in = fopen(f.c_str(), "rb");
        if (!in) { perror(("birch: " + f).c_str()); rc = 1; continue; }
        std::string outName;
        FILE* out = nullptr;
        if (o.op == Opts::T) out = nullptr;
        else if (o.toStdout) out = stdout;
        else {
            if (o.op == Opts::Z) outName = f + ".bz2";
            else if (f.size() > 4 && f.compare(f.size() - 4, 4, ".bz2") == 0) outName = f.substr(0, f.size() - 4);
            else if (f.size() > 4 && f.compare(f.size() - 4, 4, ".tbz") == 0) outName = f.substr(0, f.size() - 4) + ".tar";
            else outName = f + ".out";
            struct stat st;
            if (!o.force && stat(outName.c_str(), &st) == 0) {
                fprintf(stderr, "birch: %s already exists (use -f)\n", outName.c_str());
                fclose(in); rc = 1; continue;
            }
            out = fopen(outName.c_str(), "wb");
            if (!out) { perror(("birch: " + outName).c_str()); fclose(in); rc = 1; continue; }
        }
        int r = processStream(in, out, o, f);
        fclose(in);
        if (out && out != stdout) {
            if (fclose(out) != 0) r = 1;
            if (r != 0) remove(outName.c_str());
            else if (!o.keep) remove(f.c_str());
        }
        if (r) rc = r;
    }
    if (o.toStdout) fflush(stdout);
    return rc;
}
