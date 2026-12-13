(* Assembler driver: sections, symbols, branch relaxation, layout and
   fixup resolution into bytes + relocations. *)
open Types
open Encode

type item =
  | ICode of code
  | IJump of jump
  | IData of int * expr list * int          (* size, values, line *)
  | IBytes of string
  | ISpace of int * int
  | IAlign of int * int option * int option * bool   (* align, fill, max, after-data *)

and jump = { cc : int option; target : expr; mutable long : bool; jline : int }

type section = {
  name : string;
  flags : string;
  mutable items : item list;                (* reversed while building *)
  mutable arr : item array;
  mutable offs : int array;                 (* offset of each item; length n+1 *)
  mutable last_data : bool;
  mutable nitems : int;
}

(* relocation types *)
let r_64 = 1 and r_pc32 = 2 and r_plt32 = 4 and r_32 = 10 and r_32s = 11
and r_16 = 12 and r_pc16 = 13 and r_8 = 14 and r_pc8 = 15 and r_pc64 = 24

type reloc = {
  roff : int;
  rtype : int;
  rsym : [ `Sec of string | `Sym of string ];
  addend : int64;
}

type out_section = {
  oname : string;
  oflags : string;
  data : Bytes.t;
  nobits : bool;
  size : int;
  relocs : reloc list;
  align : int;
}

type result = {
  sections : out_section list;
  symbols : (string * string * int) list;   (* name, section, offset: defined labels *)
  globals : string list;
  undefined : string list;
}

(* ---------- NOP padding exactly as GNU as emits it ---------- *)

let nop_patterns = [|
  "";
  "\x90";
  "\x66\x90";
  "\x0f\x1f\x00";
  "\x0f\x1f\x40\x00";
  "\x0f\x1f\x44\x00\x00";
  "\x66\x0f\x1f\x44\x00\x00";
  "\x0f\x1f\x80\x00\x00\x00\x00";
  "\x0f\x1f\x84\x00\x00\x00\x00\x00";
  "\x66\x0f\x1f\x84\x00\x00\x00\x00\x00";
  "\x66\x2e\x0f\x1f\x84\x00\x00\x00\x00\x00";
  "\x66\x66\x2e\x0f\x1f\x84\x00\x00\x00\x00\x00";
|]

let nop_fill n after_data =
  let b = Buffer.create n in
  let n = if after_data && n > 0 then (Buffer.add_char b '\x90'; n - 1) else n in
  let rec go n = if n > 11 then (Buffer.add_string b nop_patterns.(11); go (n - 11))
    else Buffer.add_string b nop_patterns.(n) in
  go n; Buffer.contents b

let is_code_section s = String.contains s.flags 'x'

let align_pad addr align maxs =
  let pad = (align - (addr mod align)) mod align in
  match maxs with Some m when pad > m -> 0 | _ -> pad

(* ---------- assembling ---------- *)

let assemble (src : string) : result =
  let stmts = Parse.parse_program src in
  let sections : (string, section) Hashtbl.t = Hashtbl.create 8 in
  let order = ref [] in
  let get_section name flags =
    match Hashtbl.find_opt sections name with
    | Some s -> s
    | None ->
      let s = { name; flags; items = []; arr = [||]; offs = [||]; last_data = false; nitems = 0 } in
      Hashtbl.replace sections name s; order := name :: !order; s in
  ignore (get_section ".text" "ax"); ignore (get_section ".data" "aw"); ignore (get_section ".bss" "aw");
  let cur = ref (get_section ".text" "ax") in
  (* labels: name -> (section, item index) *)
  let labels : (string, string * int) Hashtbl.t = Hashtbl.create 64 in
  let equs : (string, expr) Hashtbl.t = Hashtbl.create 16 in
  let globals = ref [] in
  let count s = s.nitems in
  (* numeric local labels *)
  let num_count : (string, int) Hashtbl.t = Hashtbl.create 8 in
  let numeric s = s <> "" && String.for_all (fun c -> c >= '0' && c <= '9') s in
  let rec rename e = match e with
    | Sym s when String.length s >= 2 && numeric (String.sub s 0 (String.length s - 1)) ->
      let base = String.sub s 0 (String.length s - 1) in
      let k = Option.value ~default:0 (Hashtbl.find_opt num_count base) in
      (match s.[String.length s - 1] with
       | 'b' -> if k = 0 then fail "undefined local label %s" s;
         Sym (Printf.sprintf ".L%s\002%d" base k)
       | 'f' -> Sym (Printf.sprintf ".L%s\002%d" base (k + 1))
       | _ -> e)
    | Num _ | Sym _ | Dot -> e
    | Neg a -> Neg (rename a) | Not a -> Not (rename a)
    | Bin (c, a, b) -> Bin (c, rename a, rename b) in
  let rename_op = function
    | I e -> I (rename e) | L e -> L (rename e)
    | M m -> M { m with disp = rename m.disp }
    | op -> op in
  (* constant evaluation available at encode time *)
  let rec const_now depth e : int64 option =
    if depth > 50 then None else
    let c = const_now (depth + 1) in
    match e with
    | Num n -> Some n
    | Sym s -> (match Hashtbl.find_opt equs s with Some e -> c e | None -> None)
    | Dot -> None
    | Neg a -> Option.map Int64.neg (c a)
    | Not a -> Option.map Int64.lognot (c a)
    | Bin (op, a, b) ->
      (match c a, c b with
       | Some x, Some y ->
         (match op with
          | '+' -> Some (Int64.add x y) | '-' -> Some (Int64.sub x y)
          | '*' -> Some (Int64.mul x y)
          | '/' -> if y = 0L then None else Some (Int64.div x y)
          | '%' -> if y = 0L then None else Some (Int64.rem x y)
          | '<' -> Some (Int64.shift_left x (Int64.to_int y))
          | '>' -> Some (Int64.shift_right x (Int64.to_int y))
          | '&' -> Some (Int64.logand x y) | '|' -> Some (Int64.logor x y)
          | '^' -> Some (Int64.logxor x y) | _ -> None)
       | _ -> None) in
  let env = { const = const_now 0; expand = Hashtbl.find_opt equs } in
  let dot_count = ref 0 in
  let rec has_dot = function
    | Dot -> true | Num _ | Sym _ -> false
    | Neg a | Not a -> has_dot a | Bin (_, a, b) -> has_dot a || has_dot b in
  let rec subst_dot l = function
    | Dot -> Sym l | (Num _ | Sym _) as e -> e
    | Neg a -> Neg (subst_dot l a) | Not a -> Not (subst_dot l a)
    | Bin (c, a, b) -> Bin (c, subst_dot l a, subst_dot l b) in
  let push s it = s.items <- it :: s.items; s.nitems <- s.nitems + 1 in
  List.iter (fun (line, st) ->
      try
        let s = !cur in
        match st with
        | Label l ->
          let l = if numeric l then begin
              let k = 1 + Option.value ~default:0 (Hashtbl.find_opt num_count l) in
              Hashtbl.replace num_count l k; Printf.sprintf ".L%s\002%d" l k
            end else l in
          if Hashtbl.mem labels l || Hashtbl.mem equs l then fail "symbol '%s' is already defined" l;
          Hashtbl.replace labels l (s.name, count s)
        | Insn { prefixes; mnem; ops; _ } ->
          let ops = lmap rename_op ops in
          (match Encode.encode env prefixes mnem ops with
           | Code c -> push s (ICode c)
           | Jump (cc, target) -> push s (IJump { cc; target; long = false; jline = line }));
          s.last_data <- false
        | Data (size, es) -> push s (IData (size, lmap rename es, line)); s.last_data <- true
        | Ascii (str, z) -> push s (IBytes (if z then str ^ "\000" else str)); s.last_data <- true
        | Space (n, fill) ->
          (match const_now 0 (rename n) with
           | Some n -> push s (ISpace (Int64.to_int n, fill))
           | None -> fail "non-constant .space size");
          s.last_data <- true
        | Align (a, fill, maxs) -> push s (IAlign (a, fill, maxs, s.last_data))
        | Section (name, flags) -> cur := get_section name flags
        | Global g -> if not (List.mem g !globals) then globals := g :: !globals
        | Equ (n, e) ->
          if Hashtbl.mem labels n then fail "symbol '%s' is already defined" n;
          (* '.' in an equate means the location of the .equ itself *)
          let e = rename e in
          let e = if has_dot e then begin
              incr dot_count;
              let l = Printf.sprintf ".Ldot\002%d" !dot_count in
              Hashtbl.replace labels l (s.name, count s); subst_dot l e
            end else e in
          Hashtbl.replace equs n e
      with Error m -> fail "line %d: %s" line m) stmts;
  let secs = List.rev_map (Hashtbl.find sections) !order in
  List.iter (fun s -> s.arr <- Array.of_list (List.rev s.items);
              s.offs <- Array.make (Array.length s.arr + 1) 0) secs;
  let globals = List.rev !globals in
  let global_set = Hashtbl.create 64 in
  List.iter (fun g -> Hashtbl.replace global_set g ()) globals;
  let is_global n = Hashtbl.mem global_set n in
  (* ---- symbolic evaluation after layout ---- *)
  let label_off name =
    match Hashtbl.find_opt labels name with
    | Some (sec, idx) -> Some (sec, (Hashtbl.find sections sec).offs.(idx))
    | None -> None in
  (* value: (section option, global name option, offset) *)
  let rec eval ~cur_sec ~dot depth e : string option * string option * int64 =
    if depth > 50 then fail "recursive symbol definition";
    let ev = eval ~cur_sec ~dot (depth + 1) in
    match e with
    | Num n -> None, None, n
    | Dot -> Some cur_sec, None, Int64.of_int dot
    | Sym s ->
      (match Hashtbl.find_opt equs s with
       | Some e -> ev e
       | None ->
         match label_off s with
         | Some (sec, off) -> Some sec, (if is_global s then Some s else None), Int64.of_int off
         | None -> None, Some s, 0L)
    | Neg a -> (match ev a with None, None, n -> None, None, Int64.neg n | _ -> fail "can't negate a symbol")
    | Not a -> (match ev a with None, None, n -> None, None, Int64.lognot n | _ -> fail "can't invert a symbol")
    | Bin (op, a, b) ->
      let (sa, ga, xa) = ev a and (sb, gb, xb) = ev b in
      match op, (sa, ga), (sb, gb) with
      | '+', (None, None), _ -> sb, gb, Int64.add xa xb
      | '+', _, (None, None) -> sa, ga, Int64.add xa xb
      | '-', _, (None, None) -> sa, ga, Int64.sub xa xb
      | '-', (Some s1, _), (Some s2, _) when s1 = s2 -> None, None, Int64.sub xa xb
      | _, (None, None), (None, None) ->
        (match const_now 0 (Bin (op, Num xa, Num xb)) with
         | Some v -> None, None, v | None -> fail "bad constant expression")
      | _ -> fail "expression too complex for a relocation: %s" (expr_to_string e) in
  (* pc-relative data: a - b with b in the current section (e.g. "sym - .") *)
  let eval_data ~cur_sec ~dot e =
    match e with
    | Bin ('-', a, b) ->
      (match eval ~cur_sec ~dot 0 b with
       | Some s2, None, xb when s2 = cur_sec ->
         (match eval ~cur_sec ~dot 0 a with
          | Some s1, _, _ when s1 = cur_sec -> `Plain (eval ~cur_sec ~dot 0 e)
          | (_, Some _, _) | (Some _, _, _) as va -> `Pcrel (va, xb)
          | v -> `Plain (match v with None, None, xa -> None, None, Int64.sub xa xb | v -> v))
       | _ -> `Plain (eval ~cur_sec ~dot 0 e))
    | _ -> `Plain (eval ~cur_sec ~dot 0 e) in
  (* ---- layout & relaxation (per section) ---- *)
  let jump_target s (j : jump) =
    (* Some (item index, addend) when the jump can be relaxed within s *)
    let rec split e = match e with
      | Sym n -> Some (n, 0L)
      | Bin ('+', a, Num k) -> Option.map (fun (n, x) -> n, Int64.add x k) (split a)
      | Bin ('-', a, Num k) -> Option.map (fun (n, x) -> n, Int64.sub x k) (split a)
      | _ -> None in
    match split j.target with
    | Some (n, add) when not (Hashtbl.mem equs n) ->
      (match Hashtbl.find_opt labels n with
       | Some (sec, idx) when sec = s.name -> Some (idx, Int64.to_int add)
       | _ -> None)
    | _ -> None in
  let item_size s i addr =
    match s.arr.(i) with
    | ICode c -> Bytes.length c.bytes
    | IJump j -> if j.long then (if j.cc = None then 5 else 6) else 2
    | IData (sz, es, _) -> sz * List.length es
    | IBytes b -> String.length b
    | ISpace (n, _) -> n
    | IAlign (a, _, m, _) -> align_pad addr a m in
  List.iter (fun s ->
      let n = Array.length s.arr in
      (* jumps that cannot be relaxed are long from the start *)
      Array.iter (function IJump j -> if jump_target s j = None then j.long <- true | _ -> ()) s.arr;
      let layout () = let a = ref 0 in
        for i = 0 to n - 1 do s.offs.(i) <- !a; a := !a + item_size s i !a done; s.offs.(n) <- !a in
      layout ();
      (* regions: a new one starts after every alignment item *)
      let region = Array.make (n + 1) 0 in
      for i = 1 to n do
        (* gas creates no alignment frag at all for a 1-byte alignment *)
        region.(i) <- region.(i - 1) + (match s.arr.(i - 1) with IAlign (a, _, _, _) when a > 1 -> 1 | _ -> 0)
      done;
      let changed = ref true in
      while !changed do
        changed := false;
        let old = Array.copy s.offs in
        let a = ref 0 in
        for i = 0 to n - 1 do
          s.offs.(i) <- !a;
          (match s.arr.(i) with
           | IJump j when not j.long ->
             (match jump_target s j with
              | Some (ti, add) ->
                (* gas relax_frag(): a forward target that has not been
                   moved yet in this pass gets the accumulated stretch only
                   if no alignment lies in between (same "region") or the
                   stretch is negative; otherwise its old address is used,
                   and a target that would then appear behind us is ignored. *)
                let stretch = !a - old.(i) in
                let tgt, skip =
                  if ti <= i then s.offs.(ti), false
                  else if stretch = 0 then old.(ti), false
                  else if stretch < 0 || region.(ti) = region.(i) then old.(ti) + stretch, false
                  else old.(ti), old.(ti) < !a in
                let d = tgt + add - (!a + 2) in
                if not skip && (d < -128 || d > 127) then (j.long <- true; changed := true)
              | None -> j.long <- true; changed := true)
           | _ -> ());
          a := !a + item_size s i !a
        done;
        s.offs.(n) <- !a;
        if not !changed then begin
          (* verify with exact final addresses *)
          layout ();
          Array.iteri (fun i it -> match it with
              | IJump j when not j.long ->
                (match jump_target s j with
                 | Some (ti, add) ->
                   let d = s.offs.(ti) + add - (s.offs.(i) + 2) in
                   if d < -128 || d > 127 then (j.long <- true; changed := true)
                 | None -> ())
              | _ -> ()) s.arr;
          if !changed then layout ()
        end
      done) secs;
  (* ---- emit bytes and relocations ---- *)
  let undefined = ref [] in
  let note_undef = function
    | (None, Some g, _) when not (Hashtbl.mem labels g) ->
      if not (List.mem g !undefined) then undefined := g :: !undefined
    | _ -> () in
  let reloc_target (sec, g, off) =
    (* returns (symbol, addend) for a relocation against value *)
    match sec, g with
    | _, Some name ->
      let base = match label_off name with Some (_, o) -> Int64.of_int o | None -> 0L in
      `Sym name, Int64.sub off base
    | Some s, None -> `Sec s, off
    | None, None -> assert false in
  let outs = lmap (fun s ->
      let size = s.offs.(Array.length s.arr) in
      let nobits = s.name = ".bss" || starts_with ".bss." s.name in
      let buf = Bytes.make size '\000' in
      let relocs = ref [] in
      let put_int off v n =
        for k = 0 to n - 1 do
          Bytes.set buf (off + k) (Char.chr (Int64.to_int (Int64.logand (Int64.shift_right_logical v (8 * k)) 0xffL)))
        done in
      let add_reloc roff rtype v =
        note_undef v;
        let rsym, addend = reloc_target v in
        relocs := { roff; rtype; rsym; addend } :: !relocs in
      let maxalign = ref 1 in
      Array.iteri (fun i it ->
          let off = s.offs.(i) in
          match it with
          | ICode c ->
            if nobits then fail "instructions in %s" s.name;
            Bytes.blit c.bytes 0 buf off (Bytes.length c.bytes);
            let len = Bytes.length c.bytes in
            List.iter (fun f ->
                let p = off + f.off in
                let v = eval ~cur_sec:s.name ~dot:off 0 f.e in
                let after = Int64.of_int (len - f.off) in
                match f.kind, v with
                | (Pc32 | Branch32), (Some sec, None, x) when sec = s.name ->
                  put_int p (Int64.sub x (Int64.of_int (off + len))) 4
                | (Pc32 | Branch32), (None, None, _) -> fail "absolute branch/rip target not supported"
                | Pc32, v -> let (a, b, x) = v in add_reloc p r_pc32 (a, b, Int64.sub x after)
                | Branch32, ((_, Some _, _) as v) -> let (a, b, x) = v in add_reloc p r_plt32 (a, b, Int64.sub x after)
                | Branch32, v -> let (a, b, x) = v in add_reloc p r_pc32 (a, b, Int64.sub x after)
                | k, (None, None, x) ->
                  let n = match k with F8 -> 1 | F16 -> 2 | F64 -> 8 | _ -> 4 in put_int p x n
                | k, v ->
                  let t = match k with F8 -> r_8 | F16 -> r_16 | F32 -> r_32 | F32S -> r_32s | _ -> r_64 in
                  add_reloc p t v) c.fixups
          | IJump j ->
            let len = if j.long then (if j.cc = None then 5 else 6) else 2 in
            let opc = match j.long, j.cc with
              | false, None -> "\xeb" | false, Some c -> String.make 1 (Char.chr (0x70 + c))
              | true, None -> "\xe9" | true, Some c -> "\x0f" ^ String.make 1 (Char.chr (0x80 + c)) in
            Bytes.blit_string opc 0 buf off (String.length opc);
            let p = off + String.length opc in
            let v = try eval ~cur_sec:s.name ~dot:off 0 j.target with Error m -> fail "line %d: %s" j.jline m in
            (match v with
             | (_, _, x) when jump_target s j <> None ->
               put_int p (Int64.sub x (Int64.of_int (off + len))) (len - String.length opc)
             | (a, (Some _ as b), x) -> add_reloc p r_plt32 (a, b, Int64.sub x 4L)
             | (Some a, None, x) -> add_reloc p r_pc32 (Some a, None, Int64.sub x 4L)
             | _ -> fail "line %d: bad jump target" j.jline)
          | IData (sz, es, line) ->
            List.iteri (fun k e ->
                let p = off + k * sz in
                try
                  match eval_data ~cur_sec:s.name ~dot:p e with
                  | `Plain (None, None, x) -> if not nobits then put_int p x sz
                  | `Plain v ->
                    if nobits then fail "relocation in %s" s.name;
                    add_reloc p (match sz with 1 -> r_8 | 2 -> r_16 | 4 -> r_32 | _ -> r_64) v
                  | `Pcrel ((a, b, xa), xb) ->
                    add_reloc p (match sz with 1 -> r_pc8 | 2 -> r_pc16 | 4 -> r_pc32 | _ -> r_pc64)
                      (a, b, Int64.add (Int64.sub xa xb) (Int64.of_int p))
                with Error m -> fail "line %d: %s" line m) es
          | IBytes str -> if not nobits then Bytes.blit_string str 0 buf off (String.length str)
          | ISpace (n, fill) -> if not nobits then Bytes.fill buf off n (Char.chr fill)
          | IAlign (a, fill, _, after_data) ->
            maxalign := max !maxalign a;
            let pad = s.offs.(i + 1) - off in
            if pad > 0 && not nobits then begin
              match fill with
              | (None | Some 0x90) when is_code_section s ->
                Bytes.blit_string (nop_fill pad after_data) 0 buf off pad
              | Some f -> Bytes.fill buf off pad (Char.chr (f land 255))
              | None -> ()
            end) s.arr;
      { oname = s.name; oflags = s.flags; data = buf; nobits; size; relocs = List.rev !relocs; align = !maxalign })
      secs in
  let symbols = Hashtbl.fold (fun name (sec, idx) acc ->
      (name, sec, (Hashtbl.find sections sec).offs.(idx)) :: acc) labels [] in
  let symbols = List.sort (fun (_, s1, o1) (_, s2, o2) -> compare (s1, o1) (s2, o2)) symbols in
  List.iter (fun g -> if not (Hashtbl.mem labels g) && not (List.mem g !undefined) then undefined := g :: !undefined) globals;
  { sections = outs; symbols; globals; undefined = List.rev !undefined }
