// Burrows-Wheeler transform of the *cyclic* rotations of a block, the way
// bzip2 defines it, built on a linear-time SA-IS suffix array.
//
// Primitive blocks (almost all of them): rotate to the least rotation, which
// is a Lyndon word, and sort its suffixes with SA-IS; for a Lyndon word that
// is the same as sorting its rotations, so no doubled string is needed.
//
// Periodic blocks: some rotations are identical, their relative order decides
// origPtr, and bzip2's order comes from the quirks of its fallback sort, so
// those blocks go through a faithful port of it.
#pragma once
#include <cstdint>
#include <vector>
#include <algorithm>

namespace birch {

namespace sais_detail {

// Bucket heads (end=false) or tails (end=true) from per-symbol counts.
inline void getBuckets(const std::vector<int>& cnt, int K, std::vector<int>& bkt, bool end) {
    int sum = 0;
    for (int k = 0; k < K; k++) { sum += cnt[k]; bkt[k] = end ? sum : sum - cnt[k]; }
}

// s[0..n) over alphabet [0,K), s[n-1] == 0 is a unique smallest sentinel.
inline void sais(const int* s, int* SA, int n, int K) {
    std::vector<char> t(n);
    t[n - 1] = 1;
    for (int i = n - 2; i >= 0; i--)
        t[i] = s[i] < s[i + 1] || (s[i] == s[i + 1] && t[i + 1]);
    auto isLMS = [&](int i) { return i > 0 && t[i] && !t[i - 1]; };
    std::vector<int> bkt(K), cnt(K, 0);
    for (int i = 0; i < n; i++) cnt[s[i]]++;

    auto induce = [&]() {
        getBuckets(cnt, K, bkt, false);
        for (int i = 0; i < n; i++) {
            int j = SA[i] - 1;
            if (SA[i] > 0 && !t[j]) SA[bkt[s[j]]++] = j;
        }
        getBuckets(cnt, K, bkt, true);
        for (int i = n - 1; i >= 0; i--) {
            int j = SA[i] - 1;
            if (SA[i] > 0 && t[j]) SA[--bkt[s[j]]] = j;
        }
    };

    // Stage 1: sort LMS substrings by induction.
    getBuckets(cnt, K, bkt, true);
    std::fill(SA, SA + n, -1);
    for (int i = 1; i < n; i++) if (isLMS(i)) SA[--bkt[s[i]]] = i;
    induce();

    int n1 = 0;
    for (int i = 0; i < n; i++) if (isLMS(SA[i])) SA[n1++] = SA[i];
    std::fill(SA + n1, SA + n, -1);
    int name = 0, prev = -1;
    for (int i = 0; i < n1; i++) {
        int pos = SA[i];
        bool diff = false;
        for (int d = 0; d < n; d++) {
            if (prev == -1 || s[pos + d] != s[prev + d] || t[pos + d] != t[prev + d]) { diff = true; break; }
            if (d > 0 && (isLMS(pos + d) || isLMS(prev + d))) break;
        }
        if (diff) { name++; prev = pos; }
        SA[n1 + pos / 2] = name - 1;
    }
    for (int i = n - 1, j = n - 1; i >= n1; i--) if (SA[i] >= 0) SA[j--] = SA[i];

    // Stage 2: sort the reduced problem (recursively if names are not unique).
    int* s1 = SA + n - n1;
    int* SA1 = SA;
    if (name < n1) sais(s1, SA1, n1, name);
    else for (int i = 0; i < n1; i++) SA1[s1[i]] = i;

    // Stage 3: induce the full suffix array from the sorted LMS suffixes.
    getBuckets(cnt, K, bkt, true);
    for (int i = 1, j = 0; i < n; i++) if (isLMS(i)) s1[j++] = i;
    for (int i = 0; i < n1; i++) SA1[i] = s1[SA1[i]];
    std::fill(SA + n1, SA + n, -1);
    for (int i = n1 - 1; i >= 0; i--) { int j = SA[i]; SA[i] = -1; SA[--bkt[s[j]]] = j; }
    induce();
}

} // namespace sais_detail

// Smallest period p of b such that b is p repeated n/p times (p == n if none).
inline int cyclicPeriod(const uint8_t* b, int n) {
    std::vector<int> pi(n, 0);
    for (int i = 1; i < n; i++) {
        int k = pi[i - 1];
        while (k > 0 && b[i] != b[k]) k = pi[k - 1];
        if (b[i] == b[k]) k++;
        pi[i] = k;
    }
    int p = n - pi[n - 1];
    return (n % p == 0) ? p : n;
}

// ---------------------------------------------------------------------------
// bzip2's fallbackSort (blocksort.c), ported faithfully.  Only periodic blocks
// need it: there, whole groups of rotations are identical, and which slot
// rotation 0 lands in is decided by fallbackQSort3's pseudo-random pivots
// (r = (r*7621 + 1) % 32768) and the shell/insertion sort below them.  bzip2
// always ends up here for such blocks: below 10000 bytes directly, above
// that because comparing identical rotations exhausts mainSort's budget.
namespace fallback {

inline void simpleSort(uint32_t* fmap, const uint32_t* eclass, int lo, int hi) {
    if (lo == hi) return;
    if (hi - lo > 3) {
        for (int i = hi - 4; i >= lo; i--) {
            uint32_t tmp = fmap[i], ec = eclass[tmp];
            int j;
            for (j = i + 4; j <= hi && ec > eclass[fmap[j]]; j += 4) fmap[j - 4] = fmap[j];
            fmap[j - 4] = tmp;
        }
    }
    for (int i = hi - 1; i >= lo; i--) {
        uint32_t tmp = fmap[i], ec = eclass[tmp];
        int j;
        for (j = i + 1; j <= hi && ec > eclass[fmap[j]]; j++) fmap[j - 1] = fmap[j];
        fmap[j - 1] = tmp;
    }
}

inline void qsort3(uint32_t* fmap, const uint32_t* eclass, int loSt, int hiSt) {
    int stackLo[100], stackHi[100], sp = 0;
    uint32_t r = 0;
    stackLo[sp] = loSt; stackHi[sp] = hiSt; sp++;
    auto vswap = [&](int a, int b, int n) { while (n-- > 0) std::swap(fmap[a++], fmap[b++]); };
    while (sp > 0) {
        sp--;
        int lo = stackLo[sp], hi = stackHi[sp];
        if (hi - lo < 10) { simpleSort(fmap, eclass, lo, hi); continue; }
        r = ((r * 7621) + 1) % 32768;
        uint32_t r3 = r % 3, med;
        if (r3 == 0) med = eclass[fmap[lo]];
        else if (r3 == 1) med = eclass[fmap[(lo + hi) >> 1]];
        else med = eclass[fmap[hi]];
        int unLo = lo, ltLo = lo, unHi = hi, gtHi = hi;
        for (;;) {
            for (;;) {
                if (unLo > unHi) break;
                int32_t d = int32_t(eclass[fmap[unLo]]) - int32_t(med);
                if (d == 0) { std::swap(fmap[unLo], fmap[ltLo]); ltLo++; unLo++; continue; }
                if (d > 0) break;
                unLo++;
            }
            for (;;) {
                if (unLo > unHi) break;
                int32_t d = int32_t(eclass[fmap[unHi]]) - int32_t(med);
                if (d == 0) { std::swap(fmap[unHi], fmap[gtHi]); gtHi--; unHi--; continue; }
                if (d < 0) break;
                unHi--;
            }
            if (unLo > unHi) break;
            std::swap(fmap[unLo], fmap[unHi]); unLo++; unHi--;
        }
        if (gtHi < ltLo) continue;
        int n = std::min(ltLo - lo, unLo - ltLo); vswap(lo, unLo - n, n);
        int m = std::min(hi - gtHi, gtHi - unHi); vswap(unLo, hi - m + 1, m);
        n = lo + (unLo - ltLo) - 1;
        m = hi - (gtHi - unHi) + 1;
        if (n - lo > hi - m) {
            stackLo[sp] = lo; stackHi[sp] = n; sp++;
            stackLo[sp] = m; stackHi[sp] = hi; sp++;
        } else {
            stackLo[sp] = m; stackHi[sp] = hi; sp++;
            stackLo[sp] = lo; stackHi[sp] = n; sp++;
        }
    }
}

inline void sort(const uint8_t* block, int nblock, std::vector<uint32_t>& fmap) {
    fmap.assign(nblock, 0);
    std::vector<uint32_t> eclass(nblock);
    std::vector<uint32_t> bhtab(nblock / 32 + 8, 0);
    auto SET = [&](int z) { bhtab[z >> 5] |= 1u << (z & 31); };
    auto CLR = [&](int z) { bhtab[z >> 5] &= ~(1u << (z & 31)); };
    auto ISSET = [&](int z) { return (bhtab[z >> 5] & (1u << (z & 31))) != 0; };
    auto WORD = [&](int z) { return bhtab[z >> 5]; };
    auto UNALIGNED = [](int z) { return (z & 31) != 0; };

    int ftab[257] = {0};
    for (int i = 0; i < nblock; i++) ftab[block[i]]++;
    for (int i = 1; i < 257; i++) ftab[i] += ftab[i - 1];
    for (int i = 0; i < nblock; i++) { int j = block[i]; int k = --ftab[j]; fmap[k] = uint32_t(i); }
    for (int i = 0; i < 256; i++) SET(ftab[i]);
    for (int i = 0; i < 32; i++) { SET(nblock + 2 * i); CLR(nblock + 2 * i + 1); }

    int H = 1;
    for (;;) {
        int j = 0;
        for (int i = 0; i < nblock; i++) {
            if (ISSET(i)) j = i;
            int k = int(fmap[i]) - H; if (k < 0) k += nblock;
            eclass[k] = uint32_t(j);
        }
        int nNotDone = 0, r = -1;
        for (;;) {
            int k = r + 1;
            while (ISSET(k) && UNALIGNED(k)) k++;
            if (ISSET(k)) { while (WORD(k) == 0xffffffffu) k += 32; while (ISSET(k)) k++; }
            int l = k - 1;
            if (l >= nblock) break;
            while (!ISSET(k) && UNALIGNED(k)) k++;
            if (!ISSET(k)) { while (WORD(k) == 0) k += 32; while (!ISSET(k)) k++; }
            r = k - 1;
            if (r >= nblock) break;
            if (r > l) {
                nNotDone += r - l + 1;
                qsort3(fmap.data(), eclass.data(), l, r);
                int64_t cc = -1;
                for (int i = l; i <= r; i++) {
                    int64_t cc1 = eclass[fmap[i]];
                    if (cc != cc1) { SET(i); cc = cc1; }
                }
            }
        }
        H *= 2;
        if (H > nblock || nNotDone == 0) break;
    }
}

} // namespace fallback

// Start of the lexicographically least rotation (two-pointer method, O(n)).
inline int leastRotation(const uint8_t* b, int n) {
    int i = 0, j = 1, k = 0;
    while (i < n && j < n && k < n) {
        uint8_t x = b[(i + k) % n], y = b[(j + k) % n];
        if (x == y) { k++; continue; }
        if (x > y) i += k + 1; else j += k + 1;
        if (i == j) j++;
        k = 0;
    }
    return std::min(i, j);
}

// ptr[i] = start of the i-th smallest rotation.  Returns origPtr (the rank of
// rotation 0), using bzip2 1.0.8's ordering of equal rotations.
inline int cyclicSort(const uint8_t* block, int n, std::vector<int>& ptr) {
    ptr.assign(n, 0);
    if (n == 1) return 0;
    if (cyclicPeriod(block, n) < n) {
        std::vector<uint32_t> fmap;
        fallback::sort(block, n, fmap);
        int orig = 0;
        for (int i = 0; i < n; i++) { ptr[i] = int(fmap[i]); if (fmap[i] == 0) orig = i; }
        return orig;
    }
    // The block is primitive, so its least rotation w is a Lyndon word, and
    // for a Lyndon word the order of its suffixes (shorter = smaller) equals
    // the order of its rotations: if suffix v is a prefix of suffix u, the
    // rotations continue with w versus a proper suffix of w, and w is smaller
    // than all of those.  So one suffix array of n+1 symbols is enough.
    int r = leastRotation(block, n);
    std::vector<int> s(n + 1), SA(n + 1);
    for (int i = 0; i < n; i++) s[i] = block[(r + i) % n] + 1;
    s[n] = 0;
    sais_detail::sais(s.data(), SA.data(), n + 1, 257);
    for (int i = 1; i <= n; i++) ptr[i - 1] = (SA[i] + r) % n;
    for (int i = 0; i < n; i++) if (ptr[i] == 0) return i;
    return 0;
}

} // namespace birch
