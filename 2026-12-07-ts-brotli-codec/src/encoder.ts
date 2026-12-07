// Brotli encoder: LZ77 parse -> meta-blocks with context-modelled literals.
import { BitWriter } from "./bitwriter.js";
import { parse, type ParseOptions } from "./lz77.js";
import { buildCostModel, optimalParse } from "./zopfli.js";
import { clusterHistograms, splitSymbols, toBlockSplit } from "./blocksplit.js";
import { CONTEXT_LUT, CONTEXT_LSB6, CONTEXT_MSB6, CONTEXT_SIGNED, CONTEXT_UTF8 } from "./tables.js";
import {
  EncoderState, writeLastEmpty, writeMetaBlock, writeUncompressed, writeWbits,
  type Command, type MetaBlockPlan,
} from "./writer.js";

export interface EncodeOptions {
  quality?: number; // 0..11
  lgwin?: number; // 10..24
  metaBlockSize?: number;
}

export interface EncodeStats {
  metaBlocks: number;
  uncompressed: number;
  commands: number;
  dictionaryRefs: number;
  modes: number[];
  trees: number[];
}

function parseOptions(q: number, window: number): ParseOptions {
  if (q <= 1) return { window, chainDepth: 2, lazy: 0, dictionary: false, niceLen: 32 };
  if (q <= 4) return { window, chainDepth: 8, lazy: 0, dictionary: false, niceLen: 64 };
  if (q <= 7) return { window, chainDepth: 32, lazy: 1, dictionary: false, niceLen: 128 };
  if (q <= 9) return { window, chainDepth: 128, lazy: 1, dictionary: true, niceLen: 256 };
  return { window, chainDepth: 1024, lazy: 2, dictionary: true, niceLen: 1024 };
}

// ---------------------------------------------------------------- literal context modelling

function entropyBits(h: Float64Array, total: number): number {
  if (total === 0) return 0;
  let bits = 0, used = 0;
  for (let i = 0; i < h.length; i++) {
    const c = h[i];
    if (c > 0) {
      bits -= c * Math.log2(c / total);
      used++;
    }
  }
  // approximate cost of transmitting the code itself
  return bits + (used <= 4 ? 12 : 20 + 3.5 * used);
}

interface Cluster {
  h: Float64Array;
  total: number;
  cost: number;
  members: number[];
}

/**
 * Cluster the 64 per-context literal histograms of one context mode into at
 * most `maxTrees` prefix codes by greedy agglomerative merging.
 */
function clusterContexts(hists: Float64Array[], maxTrees: number): { cost: number; map: Uint8Array; ntrees: number } {
  const clusters: Cluster[] = [];
  for (let c = 0; c < 64; c++) {
    let t = 0;
    for (let i = 0; i < 256; i++) t += hists[c][i];
    if (t > 0) clusters.push({ h: hists[c], total: t, cost: entropyBits(hists[c], t), members: [c] });
  }
  if (clusters.length === 0) return { cost: 0, map: new Uint8Array(64), ntrees: 1 };
  const mergedCost = (a: Cluster, b: Cluster): number => {
    const h = new Float64Array(256);
    for (let i = 0; i < 256; i++) h[i] = a.h[i] + b.h[i];
    return entropyBits(h, a.total + b.total);
  };
  // pairwise delta cache
  let k = clusters.length;
  const delta: number[][] = [];
  for (let i = 0; i < k; i++) {
    delta.push([]);
    for (let j = 0; j < k; j++) delta[i].push(j > i ? mergedCost(clusters[i], clusters[j]) - clusters[i].cost - clusters[j].cost : 0);
  }
  const alive = clusters.map(() => true);
  let count = k;
  for (;;) {
    let bi = -1, bj = -1, bd = Infinity;
    for (let i = 0; i < k; i++) {
      if (!alive[i]) continue;
      for (let j = i + 1; j < k; j++) if (alive[j] && delta[i][j] < bd) { bd = delta[i][j]; bi = i; bj = j; }
    }
    if (bi < 0 || (count <= maxTrees && bd > 0)) break;
    const a = clusters[bi], b = clusters[bj];
    const h = new Float64Array(256);
    for (let i = 0; i < 256; i++) h[i] = a.h[i] + b.h[i];
    clusters[bi] = { h, total: a.total + b.total, cost: a.cost + b.cost + bd, members: a.members.concat(b.members) };
    alive[bj] = false;
    count--;
    for (let j = 0; j < k; j++) {
      if (!alive[j] || j === bi) continue;
      const [x, y] = j < bi ? [j, bi] : [bi, j];
      delta[x][y] = mergedCost(clusters[x], clusters[y]) - clusters[x].cost - clusters[y].cost;
    }
  }
  const map = new Uint8Array(64);
  let id = 0, cost = 0;
  const final = clusters.filter((_, i) => alive[i]);
  // number clusters by first context they cover (helps the IMTF/RLE coding)
  final.sort((a, b) => Math.min(...a.members) - Math.min(...b.members));
  for (const c of final) {
    for (const m of c.members) map[m] = id;
    cost += c.cost;
    id++;
  }
  // contexts with no literals map to cluster 0 (or to the neighbour, for longer zero runs)
  return { cost: cost + 6 * id, map, ntrees: id };
}

function chooseLiteralModel(data: Uint8Array, cmds: Command[], start: number, end: number, maxTrees: number) {
  const modes = maxTrees > 1 ? [CONTEXT_UTF8, CONTEXT_SIGNED, CONTEXT_LSB6, CONTEXT_MSB6] : [CONTEXT_LSB6];
  let best: { mode: number; cost: number; map: Uint8Array; ntrees: number } | null = null;
  for (const mode of modes) {
    const hists: Float64Array[] = [];
    for (let c = 0; c < 64; c++) hists.push(new Float64Array(256));
    let pos = start;
    const lb = mode << 9;
    for (const c of cmds) {
      for (let q = 0; q < c.ins; q++, pos++) {
        const p1 = pos > 0 ? data[pos - 1] : 0;
        const p2 = pos > 1 ? data[pos - 2] : 0;
        const ctx = maxTrees > 1 ? CONTEXT_LUT[lb + p1] | CONTEXT_LUT[lb + 256 + p2] : 0;
        hists[ctx][data[pos]]++;
      }
      pos += c.out ?? c.copy;
      if (pos >= end) break;
    }
    const r = clusterContexts(hists, maxTrees);
    if (!best || r.cost < best.cost) best = { mode, ...r };
  }
  return best!;
}

/**
 * Literal coding plan for one meta-block: optional block split of the literal
 * stream, then per block type the 64 contexts are clustered, and finally all
 * per-type clusters are clustered again globally into at most 256 trees.
 */
function literalPlan(data: Uint8Array, cmds: Command[], start: number, end: number, mode: number, split: boolean, maxTrees: number) {
  const bytes: number[] = [], ctxs: number[] = [];
  const lb = mode << 9;
  let pos = start;
  for (const c of cmds) {
    for (let q = 0; q < c.ins; q++, pos++) {
      bytes.push(data[pos]);
      ctxs.push(CONTEXT_LUT[lb + (pos > 0 ? data[pos - 1] : 0)] | CONTEXT_LUT[lb + 256 + (pos > 1 ? data[pos - 2] : 0)]);
    }
    pos += c.out ?? c.copy;
    if (pos >= end) break;
  }
  const sp = split ? splitSymbols(bytes, 256, 28, 4096, Math.min(32, Math.max(8, bytes.length >> 15))) : { types: new Uint8Array(bytes.length), numTypes: 1 };
  const T = sp.numTypes;
  const perType: number[][] = [];
  const all: Float64Array[] = [];
  for (let t = 0; t < T; t++) {
    const hists: Float64Array[] = [];
    for (let c = 0; c < 64; c++) hists.push(new Float64Array(256));
    for (let i = 0; i < bytes.length; i++) if (sp.types[i] === t) hists[ctxs[i]][bytes[i]]++;
    const cl = clusterHistograms(hists, maxTrees);
    const base = all.length;
    perType.push(Array.from(cl.assign, (a) => base + a));
    all.push(...cl.hists);
  }
  const g = T > 1 ? clusterHistograms(all, Math.min(256, maxTrees * 4)) : { assign: Int32Array.from(all.keys()), count: all.length };
  const cmap = new Uint8Array(64 * T);
  for (let t = 0; t < T; t++) for (let c = 0; c < 64; c++) cmap[64 * t + c] = g.assign[perType[t][c]];
  return {
    lit: toBlockSplit(sp.types, T),
    contextModes: new Array(T).fill(mode) as number[],
    litCmap: g.count > 1 ? cmap : new Uint8Array(64 * T),
    ntreesL: g.count,
  };
}

// ---------------------------------------------------------------- top level

export function compress(input: Uint8Array, opts: EncodeOptions = {}, stats?: EncodeStats): Uint8Array {
  const q = Math.max(0, Math.min(11, opts.quality ?? 9));
  let lgwin = opts.lgwin ?? 22;
  while (lgwin > 10 && 1 << (lgwin - 1) >= input.length + 16) lgwin--; // no larger than needed
  const window = (1 << lgwin) - 16;
  const w = new BitWriter(Math.max(1024, input.length >> 1));
  writeWbits(w, lgwin);
  if (input.length === 0) {
    writeLastEmpty(w);
    return w.finish();
  }
  let cmds = parse(input, parseOptions(Math.min(q, 9), window));
  if (q >= 10) {
    // optimal parsing, re-priced from the statistics of the previous parse
    const rounds = q === 10 ? 1 : 2;
    for (let r = 0; r < rounds; r++) {
      const mdl = chooseLiteralModel(input, cmds, 0, input.length, 16);
      const cm = buildCostModel(input, cmds, mdl.mode, mdl.ntrees > 1 ? mdl.map : new Uint8Array(64), mdl.ntrees, window);
      cmds = optimalParse(input, { window, chainDepth: q === 10 ? 64 : 256, niceLen: q === 10 ? 128 : 256, dictionary: true }, cm);
    }
  }
  const maxTrees = q <= 1 ? 1 : q <= 4 ? 4 : 16;
  const mbSize = opts.metaBlockSize ?? (q <= 4 ? 1 << 16 : 1 << 22);
  const st = new EncoderState();
  if (stats) Object.assign(stats, { metaBlocks: 0, uncompressed: 0, commands: cmds.length, dictionaryRefs: cmds.filter((c) => c.out !== undefined).length, modes: [], trees: [] });

  let ci = 0;
  let pos = 0;
  while (ci < cmds.length) {
    // gather commands for this meta-block
    const start = pos;
    const first = ci;
    while (ci < cmds.length && pos - start < mbSize) {
      pos += cmds[ci].ins + (cmds[ci].out ?? cmds[ci].copy);
      ci++;
    }
    const group = cmds.slice(first, ci);
    const mlen = pos - start;
    const isLast = ci === cmds.length;
    const model = chooseLiteralModel(input, group, start, pos, maxTrees);
    const split = q >= 5;
    const lp = literalPlan(input, group, start, pos, model.mode, split, maxTrees);
    const saved = { ring: st.ring.slice(), idx: st.idx };
    const tw = new BitWriter(mlen + 1024);
    writeMetaBlock(tw, input, start, mlen, group, { npostfix: 0, ndirect: 0 }, (c, syms): MetaBlockPlan => {
      const cs = split ? splitSymbols(syms.cmd, 704, 13, 1024, 8) : { types: new Uint8Array(c.commands), numTypes: 1 };
      const ds = split ? splitSymbols(syms.dist, 64, 13, 1024, 8) : { types: new Uint8Array(c.distances), numTypes: 1 };
      const distCmap = new Uint8Array(4 * ds.numTypes);
      for (let t = 0; t < ds.numTypes; t++) distCmap.fill(t, 4 * t, 4 * t + 4);
      return {
        npostfix: 0, ndirect: 0, ...lp,
        cmd: toBlockSplit(cs.types, cs.numTypes), dist: toBlockSplit(ds.types, ds.numTypes),
        distCmap, ntreesD: ds.numTypes,
      };
    }, st, window, isLast);
    if (stats) {
      stats.metaBlocks++;
      stats.modes.push(model.mode);
      stats.trees.push(lp.ntreesL);
    }
    if (tw.bitLength > (mlen + 8) * 8) {
      // incompressible: store raw (and restore the distance ring the attempt touched)
      st.ring = saved.ring;
      st.idx = saved.idx;
      writeUncompressed(w, input.subarray(start, pos));
      if (stats) stats.uncompressed++;
      if (isLast) writeLastEmpty(w);
    } else w.append(tw);
  }
  return w.finish();
}
