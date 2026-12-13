(* ELF64 writer (relocatable objects and static executables) and reader. *)
open Types
open Asm

(* ---------- little-endian buffer helpers ---------- *)

let u8 b v = Buffer.add_char b (Char.chr (v land 0xff))
let u16 b v = u8 b v; u8 b (v lsr 8)
let u32 b v = u16 b (v land 0xffff); u16 b ((v lsr 16) land 0xffff)
let u64 b (v : int64) =
  for i = 0 to 7 do
    u8 b (Int64.to_int (Int64.logand (Int64.shift_right_logical v (8 * i)) 0xffL))
  done
let u64i b v = u64 b (Int64.of_int v)
let pad_to b n = while Buffer.length b < n do u8 b 0 done
let align_up x a = if a <= 1 then x else (x + a - 1) / a * a

(* string table builder *)
let strtab names =
  let b = Buffer.create 64 in
  u8 b 0;
  let tbl = Hashtbl.create 16 in
  List.iter (fun n ->
      if n <> "" && not (Hashtbl.mem tbl n) then begin
        Hashtbl.replace tbl n (Buffer.length b); Buffer.add_string b n; u8 b 0 end) names;
  Buffer.contents b, (fun n -> if n = "" then 0 else Hashtbl.find tbl n)

let sht_progbits = 1 and sht_symtab = 2 and sht_strtab = 3 and sht_rela = 4 and sht_nobits = 8
let shf_write = 1 and shf_alloc = 2 and shf_exec = 4 and shf_info_link = 0x40

let sec_flags flags =
  (if String.contains flags 'w' then shf_write else 0)
  lor (if String.contains flags 'a' || flags = "" then shf_alloc else 0)
  lor (if String.contains flags 'x' then shf_exec else 0)

type shdr = { sh_name : string; sh_type : int; sh_flags : int; sh_addr : int; sh_off : int;
              sh_size : int; sh_link : int; sh_info : int; sh_align : int; sh_entsize : int }

let write_header b ~etype ~entry ~phoff ~phnum ~shoff ~shnum ~shstrndx =
  Buffer.add_string b "\x7fELF"; u8 b 2; u8 b 1; u8 b 1; u8 b 0; pad_to b 16;
  u16 b etype; u16 b 62 (* x86-64 *); u32 b 1;
  u64i b entry; u64i b phoff; u64i b shoff;
  u32 b 0; u16 b 64; u16 b (if phnum > 0 then 56 else 0); u16 b phnum;
  u16 b 64; u16 b shnum; u16 b shstrndx

let write_shdrs b shstr_index shdrs =
  List.iter (fun h ->
      u32 b (shstr_index h.sh_name); u32 b h.sh_type; u64i b h.sh_flags; u64i b h.sh_addr;
      u64i b h.sh_off; u64i b h.sh_size; u32 b h.sh_link; u32 b h.sh_info;
      u64i b h.sh_align; u64i b h.sh_entsize) shdrs

let null_shdr = { sh_name = ""; sh_type = 0; sh_flags = 0; sh_addr = 0; sh_off = 0; sh_size = 0;
                  sh_link = 0; sh_info = 0; sh_align = 0; sh_entsize = 0 }

(* symbols that end up in the symbol table: gas drops .L-prefixed locals *)
let visible_local name = not (starts_with ".L" name)

(* ---------- relocatable object ---------- *)

let write_object (r : result) : string =
  let secs = r.sections in
  let nsec = List.length secs in
  let sec_index name =
    let rec go i = function [] -> fail "no section %s" name
                          | s :: t -> if s.oname = name then i else go (i + 1) t in go 1 secs in
  (* symbol table: null, section symbols, locals, then globals *)
  let gset = Hashtbl.create 64 in
  List.iter (fun g -> Hashtbl.replace gset g ()) r.globals;
  let locals = List.filter (fun (n, _, _) -> not (Hashtbl.mem gset n) && visible_local n) r.symbols in
  let defined_globals = List.filter (fun (n, _, _) -> Hashtbl.mem gset n) r.symbols in
  let syms = Buffer.create 256 in
  let sym_names = ref [] in
  let add_sym name value shndx info =
    sym_names := name :: !sym_names;
    (syms, name, value, shndx, info) in
  let entries = ref [] in
  entries := add_sym "" 0 0 0 :: !entries;
  List.iter (fun s -> entries := add_sym "" 0 (sec_index s.oname) 3 (* LOCAL SECTION *) :: !entries) secs;
  List.iter (fun (n, s, o) -> entries := add_sym n o (sec_index s) 0 :: !entries) locals;
  let first_global = List.length !entries in
  List.iter (fun (n, s, o) -> entries := add_sym n o (sec_index s) 0x10 :: !entries) defined_globals;
  List.iter (fun n -> entries := add_sym n 0 0 0x10 :: !entries) r.undefined;
  let entries = List.rev !entries in
  let strtab_s, str_index = strtab (lmap (fun (_, n, _, _, _) -> n) entries) in
  List.iter (fun (_, n, v, shndx, info) ->
      u32 syms (str_index n); u8 syms info; u8 syms 0; u16 syms shndx; u64i syms v; u64i syms 0) entries;
  let index_tbl = Hashtbl.create 256 in
  List.iteri (fun i (_, n, _, shndx, info) ->
      if info = 3 then Hashtbl.replace index_tbl (`Sec shndx) i
      else if info land 0xf0 = 0x10 then Hashtbl.replace index_tbl (`Sym n) i) entries;
  let sym_index target =
    let key = match target with `Sec s -> `Sec (sec_index s) | `Sym s -> `Sym s in
    match Hashtbl.find_opt index_tbl key with Some i -> i | None -> fail "missing symbol" in
  (* rela sections *)
  let relas = List.filter_map (fun s ->
      if s.relocs = [] then None else begin
        let b = Buffer.create 64 in
        List.iter (fun rl ->
            u64i b rl.roff;
            u64 b (Int64.logor (Int64.shift_left (Int64.of_int (sym_index rl.rsym)) 32) (Int64.of_int rl.rtype));
            u64 b rl.addend) s.relocs;
        Some (s.oname, Buffer.contents b)
      end) secs in
  let names = List.map (fun s -> s.oname) secs @ List.map (fun (n, _) -> ".rela" ^ n) relas
              @ [ ".symtab"; ".strtab"; ".shstrtab" ] in
  let shstr, shstr_index = strtab names in
  let b = Buffer.create 4096 in
  pad_to b 64;
  let shdrs = ref [ null_shdr ] in
  List.iter (fun s ->
      let off = align_up (Buffer.length b) (max 1 s.align) in
      pad_to b off;
      if not s.nobits then Buffer.add_bytes b s.data;
      shdrs := { null_shdr with sh_name = s.oname; sh_type = (if s.nobits then sht_nobits else sht_progbits);
                                sh_flags = sec_flags s.oflags; sh_off = off; sh_size = s.size;
                                sh_align = max 1 s.align } :: !shdrs) secs;
  let symtab_idx = nsec + List.length relas + 1 in
  List.iter (fun (n, data) ->
      let off = align_up (Buffer.length b) 8 in pad_to b off; Buffer.add_string b data;
      shdrs := { null_shdr with sh_name = ".rela" ^ n; sh_type = sht_rela; sh_flags = shf_info_link;
                                sh_off = off; sh_size = String.length data; sh_link = symtab_idx;
                                sh_info = sec_index n; sh_align = 8; sh_entsize = 24 } :: !shdrs) relas;
  let off = align_up (Buffer.length b) 8 in pad_to b off; Buffer.add_buffer b syms;
  shdrs := { null_shdr with sh_name = ".symtab"; sh_type = sht_symtab; sh_off = off; sh_size = Buffer.length syms;
                            sh_link = symtab_idx + 1; sh_info = first_global; sh_align = 8; sh_entsize = 24 } :: !shdrs;
  let off = Buffer.length b in Buffer.add_string b strtab_s;
  shdrs := { null_shdr with sh_name = ".strtab"; sh_type = sht_strtab; sh_off = off;
                            sh_size = String.length strtab_s; sh_align = 1 } :: !shdrs;
  let off = Buffer.length b in Buffer.add_string b shstr;
  shdrs := { null_shdr with sh_name = ".shstrtab"; sh_type = sht_strtab; sh_off = off;
                            sh_size = String.length shstr; sh_align = 1 } :: !shdrs;
  let shoff = align_up (Buffer.length b) 8 in pad_to b shoff;
  let shdrs = List.rev !shdrs in
  write_shdrs b shstr_index shdrs;
  let hb = Buffer.create 64 in
  write_header hb ~etype:1 ~entry:0 ~phoff:0 ~phnum:0 ~shoff ~shnum:(List.length shdrs)
    ~shstrndx:(List.length shdrs - 1);
  let out = Buffer.to_bytes b in
  Bytes.blit_string (Buffer.contents hb) 0 out 0 64;
  Bytes.to_string out

(* ---------- static executable: resolve everything ourselves ---------- *)

let base_addr = 0x400000
let page = 0x1000

let write_executable ?(entry_sym = "_start") (r : result) : string =
  if r.undefined <> [] then fail "undefined symbol(s): %s" (String.concat ", " r.undefined);
  (* each non-empty allocated section gets its own page-aligned segment *)
  let secs = List.filter (fun s -> s.size > 0) r.sections in
  (* file-backed sections first, zero-initialised (NOBITS) ones last *)
  let secs = List.filter (fun s -> not s.nobits) secs @ List.filter (fun s -> s.nobits) secs in
  let nph = List.length secs in
  let hdr_end = 64 + 56 * nph in
  (* vaddr = base + file offset + room taken by earlier NOBITS segments,
     which keeps vaddr and offset congruent modulo the page size *)
  let placed = ref [] and fo = ref (align_up hdr_end page) and vextra = ref 0 in
  List.iter (fun s ->
      let a = max 1 s.align in
      let off = align_up !fo (max a page) in
      placed := (s, off, base_addr + off + !vextra) :: !placed;
      if s.nobits then (vextra := !vextra + align_up s.size page; fo := off)
      else fo := off + s.size) secs;
  let placed = List.rev !placed in
  let addr_of_sec name =
    match List.find_opt (fun (s, _, _) -> s.oname = name) placed with
    | Some (_, _, a) -> a | None -> base_addr in
  let sym_tbl = Hashtbl.create 1024 in
  List.iter (fun (n, sec, off) -> Hashtbl.replace sym_tbl n (sec, off)) r.symbols;
  let sec_addr_tbl = Hashtbl.create 8 in
  List.iter (fun (s, _, a) -> Hashtbl.replace sec_addr_tbl s.oname a) placed;
  let addr_of_sec name = Option.value ~default:base_addr (Hashtbl.find_opt sec_addr_tbl name) in
  let sym_addr name =
    match Hashtbl.find_opt sym_tbl name with
    | Some (sec, off) -> addr_of_sec sec + off
    | None -> fail "undefined symbol %s" name in
  let entry = if Hashtbl.mem sym_tbl entry_sym then sym_addr entry_sym else addr_of_sec ".text" in
  (* apply relocations *)
  List.iter (fun (s, _, saddr) ->
      List.iter (fun rl ->
          let sv = match rl.rsym with `Sec n -> addr_of_sec n | `Sym n -> sym_addr n in
          let v = Int64.add (Int64.of_int sv) rl.addend in
          let p = Int64.of_int (saddr + rl.roff) in
          let value, n =
            if rl.rtype = r_64 then v, 8
            else if rl.rtype = r_pc32 || rl.rtype = r_plt32 then Int64.sub v p, 4
            else if rl.rtype = r_pc64 then Int64.sub v p, 8
            else if rl.rtype = r_pc16 then Int64.sub v p, 2
            else if rl.rtype = r_pc8 then Int64.sub v p, 1
            else if rl.rtype = r_32 || rl.rtype = r_32s then v, 4
            else if rl.rtype = r_16 then v, 2 else v, 1 in
          (* range checks like a linker would do *)
          let lo, hi = match n with
            | 4 when rl.rtype = r_32 -> 0L, 0xffffffffL
            | 4 -> -2147483648L, 2147483647L
            | 2 -> -32768L, 65535L | 1 -> -128L, 255L | _ -> Int64.min_int, Int64.max_int in
          if Int64.compare value lo < 0 || Int64.compare value hi > 0 then
            fail "relocation overflow in %s at 0x%x" s.oname rl.roff;
          for k = 0 to n - 1 do
            Bytes.set s.data (rl.roff + k)
              (Char.chr (Int64.to_int (Int64.logand (Int64.shift_right_logical value (8 * k)) 0xffL)))
          done) s.relocs) placed;
  (* symbol table for debuggers/disassemblers *)
  let syms = Buffer.create 256 in
  let symlist = List.filter (fun (n, _, _) -> visible_local n) r.symbols in
  let strtab_s, str_index = strtab (lmap (fun (n, _, _) -> n) symlist) in
  let sec_idx name =
    let rec go i = function [] -> 0 | (s, _, _) :: t -> if s.oname = name then i else go (i + 1) t in go 1 placed in
  u32 syms 0; u8 syms 0; u8 syms 0; u16 syms 0; u64i syms 0; u64i syms 0;
  let gset = Hashtbl.create 64 in
  List.iter (fun g -> Hashtbl.replace gset g ()) r.globals;
  let locals = List.filter (fun (n, _, _) -> not (Hashtbl.mem gset n)) symlist in
  let globs = List.filter (fun (n, _, _) -> Hashtbl.mem gset n) symlist in
  List.iter (fun (bind, l) -> List.iter (fun (n, sec, _) ->
      u32 syms (str_index n); u8 syms bind; u8 syms 0; u16 syms (sec_idx sec);
      u64i syms (sym_addr n); u64i syms 0) l) [ 0, locals; 0x10, globs ];
  let b = Buffer.create 8192 in
  pad_to b hdr_end;
  List.iter (fun (s, off, _) -> if not s.nobits then (pad_to b off; Buffer.add_bytes b s.data)) placed;
  let names = List.map (fun (s, _, _) -> s.oname) placed @ [ ".symtab"; ".strtab"; ".shstrtab" ] in
  let shstr, shstr_index = strtab names in
  let shdrs = ref [ null_shdr ] in
  List.iter (fun (s, off, addr) ->
      shdrs := { null_shdr with sh_name = s.oname; sh_type = (if s.nobits then sht_nobits else sht_progbits);
                                sh_flags = sec_flags s.oflags; sh_addr = addr; sh_off = off; sh_size = s.size;
                                sh_align = max 1 s.align } :: !shdrs) placed;
  let nplaced = List.length placed in
  let off = align_up (Buffer.length b) 8 in pad_to b off; Buffer.add_buffer b syms;
  shdrs := { null_shdr with sh_name = ".symtab"; sh_type = sht_symtab; sh_off = off; sh_size = Buffer.length syms;
                            sh_link = nplaced + 2; sh_info = 1 + List.length locals; sh_align = 8; sh_entsize = 24 } :: !shdrs;
  let off = Buffer.length b in Buffer.add_string b strtab_s;
  shdrs := { null_shdr with sh_name = ".strtab"; sh_type = sht_strtab; sh_off = off; sh_size = String.length strtab_s; sh_align = 1 } :: !shdrs;
  let off = Buffer.length b in Buffer.add_string b shstr;
  shdrs := { null_shdr with sh_name = ".shstrtab"; sh_type = sht_strtab; sh_off = off; sh_size = String.length shstr; sh_align = 1 } :: !shdrs;
  let shoff = align_up (Buffer.length b) 8 in pad_to b shoff;
  let shdrs = List.rev !shdrs in
  write_shdrs b shstr_index shdrs;
  let out = Buffer.to_bytes b in
  let hb = Buffer.create 64 in
  write_header hb ~etype:2 ~entry ~phoff:64 ~phnum:nph ~shoff ~shnum:(List.length shdrs)
    ~shstrndx:(List.length shdrs - 1);
  List.iter (fun (s, off, addr) ->
      let flags = 4 lor (if String.contains s.oflags 'w' then 2 else 0) lor (if String.contains s.oflags 'x' then 1 else 0) in
      u32 hb 1; u32 hb flags; u64i hb off; u64i hb addr; u64i hb addr;
      u64i hb (if s.nobits then 0 else s.size); u64i hb s.size; u64i hb page) placed;
  Bytes.blit_string (Buffer.contents hb) 0 out 0 (Buffer.length hb);
  Bytes.to_string out

(* ---------- reader ---------- *)

type rsec = { rname : string; rtype : int; raddr : int; roffset : int; rsize : int;
              rlink : int; rinfo : int; rbytes : string }

let get_u8 s o = Char.code s.[o]
let get_u16 s o = get_u8 s o lor (get_u8 s (o + 1) lsl 8)
let get_u32 s o = get_u16 s o lor (get_u16 s (o + 2) lsl 16)
let get_u64 s o = Int64.logor (Int64.of_int (get_u32 s o)) (Int64.shift_left (Int64.of_int (get_u32 s (o + 4))) 32)

let cstring s o = let e = String.index_from s o '\000' in String.sub s o (e - o)

let read_sections (f : string) : rsec array =
  if String.length f < 64 || String.sub f 0 4 <> "\x7fELF" then fail "not an ELF file";
  let shoff = Int64.to_int (get_u64 f 0x28) in
  let shnum = get_u16 f 0x3c and shstrndx = get_u16 f 0x3e in
  let raw = Array.init shnum (fun i ->
      let o = shoff + 64 * i in
      (get_u32 f o, get_u32 f (o + 4), Int64.to_int (get_u64 f (o + 16)), Int64.to_int (get_u64 f (o + 24)),
       Int64.to_int (get_u64 f (o + 32)), get_u32 f (o + 40), get_u32 f (o + 44))) in
  let (_, _, _, stroff, _, _, _) = raw.(shstrndx) in
  Array.map (fun (nm, ty, addr, off, size, link, info) ->
      { rname = cstring f (stroff + nm); rtype = ty; raddr = addr; roffset = off; rsize = size;
        rlink = link; rinfo = info;
        rbytes = if ty = sht_nobits || ty = 0 then "" else String.sub f off size }) raw

(* symbols: (name, value, shndx, type) *)
let read_symbols f secs =
  match Array.to_list secs |> List.find_opt (fun s -> s.rtype = sht_symtab) with
  | None -> [||]
  | Some st ->
    let strs = secs.(st.rlink).rbytes in
    Array.init (st.rsize / 24) (fun i ->
        let o = i * 24 in
        let b = st.rbytes in
        let nm = cstring strs (get_u32 b o) in
        let info = get_u8 b (o + 4) and shndx = get_u16 b (o + 6) in
        let v = Int64.to_int (get_u64 b (o + 8)) in
        ignore f;
        let nm = if info land 0xf = 3 && shndx < Array.length secs then secs.(shndx).rname else nm in
        (nm, v, shndx, info))

(* relocations as (section, offset, type, symbol name, addend), sorted *)
let read_relocs f =
  let secs = read_sections f in
  let syms = read_symbols f secs in
  Array.to_list secs |> List.concat_map (fun s ->
      if s.rtype <> sht_rela then [] else
        List.init (s.rsize / 24) (fun i ->
            let o = i * 24 in
            let b = s.rbytes in
            let off = Int64.to_int (get_u64 b o) in
            let info = get_u64 b (o + 8) in
            let typ = Int64.to_int (Int64.logand info 0xffffffffL) in
            let si = Int64.to_int (Int64.shift_right_logical info 32) in
            let (nm, _, _, _) = syms.(si) in
            (secs.(s.rinfo).rname, off, typ, nm, get_u64 b (o + 16))))
  |> List.sort compare
