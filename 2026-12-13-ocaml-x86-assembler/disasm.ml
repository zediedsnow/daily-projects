(* x86-64 disassembler for the instruction set anvil assembles, printing
   exactly what `objdump -d -M intel` prints (binutils 2.42). *)
open Types

type insn = {
  len : int;
  text : string;          (* mnemonic + operands, objdump spacing *)
}

(* Symbol lookup with objdump's rules (find_symbol_for_address): symbols
   are sorted by value, ties broken global-first, then names not starting
   with '.', then by name; for a relocatable file a target inside the
   current section prefers a symbol of that section. *)
type sym = { value : int; name : string; sec : int; global : bool }
type symtab = { all : sym array; cur_sec : int; sec_lo : int; sec_hi : int; reloc : bool }

let sym_order a b =
  if a.value <> b.value then compare (a.value + min_int) (b.value + min_int)   (* unsigned *)
  else if a.global <> b.global then (if a.global then -1 else 1)
  else
    let da = a.name <> "" && a.name.[0] = '.' and db = b.name <> "" && b.name.[0] = '.' in
    if da <> db then (if da then 1 else -1) else compare a.name b.name

let make_symtab syms ~cur_sec ~sec_lo ~sec_hi ~reloc =
  let a = Array.of_list syms in
  Array.stable_sort sym_order a;
  { all = a; cur_sec; sec_lo; sec_hi; reloc }

(* unsigned comparison of 64-bit addresses held in OCaml ints *)
let ule x y = compare (x + min_int) (y + min_int) <= 0
let ult x y = compare (x + min_int) (y + min_int) < 0

(* objdump.c find_symbol_for_address *)
let find_symbol ?(require_sec = false) (t : symtab) vma =
  let n = Array.length t.all in
  if n = 0 then None else begin
    let sym i = t.all.(i) in
    let place = ref 0 in
    Array.iteri (fun i s -> if ule s.value vma then place := i) t.all;
    let thisplace = ref !place in
    while !thisplace > 0 && (sym (!thisplace - 1)).value = (sym !thisplace).value do decr thisplace done;
    let v = (sym !thisplace).value in
    let min = ref !thisplace and result = ref None in
    while !result = None && !min < n && (sym !min).value = v do
      if (sym !min).sec = t.cur_sec then result := Some (sym !min); incr min done;
    match !result with
    | Some s -> Some s
    | None ->
      let want () = require_sec || (t.reloc && ule t.sec_lo vma && ult vma t.sec_hi) in
      let ok i = (sym i).sec = t.cur_sec in
      if (sym !thisplace).sec <> t.cur_sec && want () then begin
        let newplace = ref n in
        (try for i = !min - 1 downto 0 do
             if ok i then begin
               if !newplace = n then newplace := i;
               if (sym i).value <> (sym !newplace).value then raise Exit;
               newplace := i
             end done with Exit -> ());
        if !newplace <> n then thisplace := !newplace
        else (try for i = !thisplace + 1 to n - 1 do if ok i then (thisplace := i; raise Exit) done with Exit -> ());
        if (sym !thisplace).sec <> t.cur_sec && want () then None else Some (sym !thisplace)
      end else Some (sym !thisplace)
  end

let hexa a = Printf.sprintf "%Lx" (Int64.of_int a)

let sym_suffix (s : sym) a =
  if s.value = a then Printf.sprintf "<%s>" s.name
  else if ult s.value a then Printf.sprintf "<%s+0x%s>" s.name (hexa (a - s.value))
  else Printf.sprintf "<%s-0x%s>" s.name (hexa (s.value - a))

let addr_text (t : symtab) a =
  match find_symbol t a with
  | None -> "0x" ^ hexa a
  | Some s -> hexa a ^ " " ^ sym_suffix s a

exception Bad

let size_ptr = function
  | 1 -> "BYTE PTR " | 2 -> "WORD PTR " | 4 -> "DWORD PTR " | 8 -> "QWORD PTR "
  | 16 -> "XMMWORD PTR " | _ -> ""

let hex64 (v : int64) = Printf.sprintf "0x%Lx" v
let mask size (v : int64) =
  match size with
  | 1 -> Int64.logand v 0xffL | 2 -> Int64.logand v 0xffffL
  | 4 -> Int64.logand v 0xffffffffL | _ -> v

(* SSE opcode table derived from the encoder's: (prefix, opcode) -> name, mem size, is_store *)
let sse_table =
  let t = Hashtbl.create 64 in
  List.iter (fun (m, (mp, op, st, msz)) ->
      let p = match mp with Some p -> p | None -> 0 in
      Hashtbl.replace t (p, op) (m, msz, false);
      (match st with Some s -> Hashtbl.replace t (p, s) (m, msz, true) | None -> ())) Encode.sse;
  t

let cc_canon = [| "o"; "no"; "b"; "ae"; "e"; "ne"; "be"; "a"; "s"; "ns"; "p"; "np"; "l"; "ge"; "le"; "g" |]

let decode (syms : symtab) (code : string) (pos : int) (vma : int) : insn =
  let n = String.length code in
  let p = ref pos in
  let byte () = if !p >= n then raise Bad else (let b = Char.code code.[!p] in incr p; b) in
  let peek () = if !p >= n then raise Bad else Char.code code.[!p] in
  (* ---- prefixes ---- *)
  let prefixes = ref [] in
  let rec scan () =
    match peek () with
    | 0x66 | 0x67 | 0xf2 | 0xf3 | 0xf0 | 0x2e | 0x3e | 0x26 | 0x36 as b ->
      prefixes := (!p, b) :: !prefixes; incr p; scan ()
    | _ -> () in
  scan ();
  let prefixes = List.rev !prefixes in
  let rex = if peek () land 0xf0 = 0x40 then byte () else 0 in
  let rex_w = rex land 8 <> 0 and rex_r = rex land 4 <> 0 and rex_x = rex land 2 <> 0 and rex_b = rex land 1 <> 0 in
  let has b = List.exists (fun (_, x) -> x = b) prefixes in
  let last_pos b = List.fold_left (fun acc (i, x) -> if x = b then i else acc) (-1) prefixes in
  let used = Hashtbl.create 4 in       (* prefix positions consumed by the instruction *)
  let use b = let i = last_pos b in if i >= 0 then Hashtbl.replace used i () in
  let p66 = has 0x66 and p67 = has 0x67 in
  (* the last of f2/f3 is the "rep" prefix *)
  let rep = List.fold_left (fun acc (_, x) -> if x = 0xf2 || x = 0xf3 then Some x else acc) None prefixes in
  let opsize () = if rex_w then 8 else if p66 then (use 0x66; 2) else 4 in
  let opsize64 () = if p66 then (use 0x66; 2) else 8 in   (* default-64 instructions *)
  let rip_target = ref None in
  (* ---- register names ---- *)
  let gpr size num =
    if size = 1 && rex = 0 && num >= 4 && num < 8 then names8h.(num - 4)
    else match size with 8 -> names64.(num) | 4 -> names32.(num) | 2 -> names16.(num) | _ -> names8.(num) in
  let xmm k = Printf.sprintf "xmm%d" k in
  (* ---- ModRM ---- *)
  let modrm = ref None in
  let get_modrm () = match !modrm with
    | Some m -> m
    | None -> let m = byte () in modrm := Some m; m in
  let reg_field () = ((get_modrm () lsr 3) land 7) lor (if rex_r then 8 else 0) in
  let is_reg () = get_modrm () lsr 6 = 3 in
  (* decode the r/m memory operand into its text (without size) *)
  let mem_text () =
    let m = get_modrm () in
    let md = m lsr 6 and rm = m land 7 in
    let areg num = if p67 then (use 0x67; names32.(num)) else names64.(num) in
    let s32 b0 = Int64.of_int32 (Int64.to_int32 b0) in
    let rd32 () = let a = byte () in let b = byte () in let c = byte () in let d = byte () in
      s32 (Int64.of_int (a lor (b lsl 8) lor (c lsl 16) lor (d lsl 24))) in
    let rd8 () = let a = byte () in Int64.of_int ((a lxor 0x80) - 0x80) in
    let sdisp d = if Int64.compare d 0L < 0 then "-" ^ hex64 (Int64.neg d) else "+" ^ hex64 d in
    if md = 0 && rm = 5 then begin
      let d = rd32 () in
      rip_target := Some d;
      Printf.sprintf "[%s+%s]" (if p67 then (use 0x67; "eip") else "rip") (hex64 d)
    end else if rm = 4 then begin
      let sib = byte () in
      let ss = sib lsr 6 and idx = ((sib lsr 3) land 7) lor (if rex_x then 8 else 0) and base = sib land 7 in
      let has_index = idx <> 4 in
      let no_base = base = 5 && md = 0 in
      let basen = base lor (if rex_b then 8 else 0) in
      let disp = match md with 0 -> if no_base then Some (rd32 ()) else None
                             | 1 -> Some (rd8 ()) | _ -> Some (rd32 ()) in
      if no_base && not has_index then
        (match disp with Some d -> "ds:" ^ hex64 d | None -> assert false)
      else begin
        let parts = (if no_base then "" else areg basen)
                    ^ (if has_index then (if no_base then "" else "+") ^ areg idx ^ "*" ^ string_of_int (1 lsl ss) else "") in
        "[" ^ parts ^ (match disp with Some d -> sdisp d | None -> "") ^ "]"
      end
    end else begin
      let basen = rm lor (if rex_b then 8 else 0) in
      let disp = match md with 0 -> None | 1 -> Some (rd8 ()) | _ -> Some (rd32 ()) in
      "[" ^ areg basen ^ (match disp with Some d -> sdisp d | None -> "") ^ "]"
    end in
  (* E operand of given size *)
  let e_op size =
    if is_reg () then gpr size ((get_modrm () land 7) lor (if rex_b then 8 else 0))
    else size_ptr size ^ mem_text () in
  let e_nosize () = if is_reg () then raise Bad else mem_text () in
  let w_op msize =
    if is_reg () then xmm ((get_modrm () land 7) lor (if rex_b then 8 else 0))
    else size_ptr msize ^ mem_text () in
  let g_op size = gpr size (reg_field ()) in
  let v_op () = xmm (reg_field ()) in
  (* ---- immediates ---- *)
  let imm8 () = Int64.of_int (byte ()) in
  let simm8 () = let b = byte () in Int64.of_int ((b lxor 0x80) - 0x80) in
  let imm16 () = let a = byte () in let b = byte () in Int64.of_int (a lor (b lsl 8)) in
  let imm32 () = let a = imm16 () in let b = imm16 () in Int64.logor a (Int64.shift_left b 16) in
  let simm32 () = Int64.of_int32 (Int64.to_int32 (imm32 ())) in
  let imm64 () = let a = imm32 () in let b = imm32 () in Int64.logor a (Int64.shift_left b 32) in
  (* imm for size: Iz is imm16 for 16-bit, imm32 (sign-extended) otherwise *)
  let iz size = if size = 2 then imm16 () else simm32 () in
  let ihex size v = hex64 (mask size v) in
  let rel_target d = vma + (!p - pos) + d in
  (* ---- decode ---- *)
  let alu = [| "add"; "or"; "adc"; "sbb"; "and"; "sub"; "xor"; "cmp" |] in
  let shifts = [| "rol"; "ror"; "rcl"; "rcr"; "shl"; "shr"; "shl"; "sar" |] in
  let mn = ref "" and ops = ref [] in
  let set m o = mn := m; ops := o in
  let op = byte () in
  (match op with
   | _ when op < 0x40 && op land 7 < 6 ->
     let k = op lsr 3 in
     (match op land 7 with
      | 0 -> let a = e_op 1 in set alu.(k) [ a; g_op 1 ]
      | 1 -> let s = opsize () in let a = e_op s in set alu.(k) [ a; g_op s ]
      | 2 -> let a = e_op 1 in set alu.(k) [ g_op 1; a ]
      | 3 -> let s = opsize () in let a = e_op s in set alu.(k) [ g_op s; a ]
      | 4 -> set alu.(k) [ "al"; ihex 1 (imm8 ()) ]
      | _ -> let s = opsize () in set alu.(k) [ gpr s 0; ihex s (iz s) ])
   | _ when op >= 0x50 && op < 0x58 ->
     set "push" [ gpr (opsize64 ()) ((op land 7) lor (if rex_b then 8 else 0)) ]
   | _ when op >= 0x58 && op < 0x60 ->
     set "pop" [ gpr (opsize64 ()) ((op land 7) lor (if rex_b then 8 else 0)) ]
   | 0x63 -> let s = opsize () in let a = e_op 4 in set "movsxd" [ g_op s; a ]
   | 0x68 -> let s = opsize64 () in set "push" [ ihex s (iz s) ]
   | 0x6a -> let s = opsize64 () in set "push" [ ihex s (simm8 ()) ]
   | 0x69 -> let s = opsize () in let a = e_op s in let g = g_op s in set "imul" [ g; a; ihex s (iz s) ]
   | 0x6b -> let s = opsize () in let a = e_op s in let g = g_op s in set "imul" [ g; a; ihex s (simm8 ()) ]
   | _ when op >= 0x70 && op < 0x80 ->
     let d = Int64.to_int (simm8 ()) in set ("j" ^ cc_canon.(op land 15)) [ addr_text syms (rel_target d) ]
   | 0x80 | 0x81 | 0x83 ->
     let s = if op = 0x80 then 1 else opsize () in
     let k = (get_modrm () lsr 3) land 7 in
     let a = e_op s in
     let v = if op = 0x81 then iz s else if op = 0x83 then simm8 () else imm8 () in
     set alu.(k) [ a; ihex s v ]
   | 0x84 -> let a = e_op 1 in set "test" [ a; g_op 1 ]
   | 0x85 -> let s = opsize () in let a = e_op s in set "test" [ a; g_op s ]
   | 0x86 -> let a = e_op 1 in set "xchg" [ a; g_op 1 ]
   | 0x87 -> let s = opsize () in let a = e_op s in set "xchg" [ a; g_op s ]
   | 0x88 -> let a = e_op 1 in set "mov" [ a; g_op 1 ]
   | 0x89 -> let s = opsize () in let a = e_op s in set "mov" [ a; g_op s ]
   | 0x8a -> let a = e_op 1 in set "mov" [ g_op 1; a ]
   | 0x8b -> let s = opsize () in let a = e_op s in set "mov" [ g_op s; a ]
   | 0x8d -> let s = opsize () in let a = e_nosize () in set "lea" [ g_op s; a ]
   | 0x8f when (get_modrm () lsr 3) land 7 = 0 -> let s = opsize64 () in set "pop" [ e_op s ]
   | 0x90 when rex_b -> let s = opsize () in set "xchg" [ gpr s 8; gpr s 0 ]
   | 0x90 when rep = Some 0xf3 -> use 0xf3; set "pause" []
   | 0x90 when p66 -> use 0x66; set "xchg" [ "ax"; "ax" ]
   | 0x90 -> set "nop" []
   | _ when op > 0x90 && op < 0x98 ->
     let s = opsize () in set "xchg" [ gpr s ((op land 7) lor (if rex_b then 8 else 0)); gpr s 0 ]
   | 0x98 -> set (match opsize () with 8 -> "cdqe" | 2 -> "cbw" | _ -> "cwde") []
   | 0x99 -> set (match opsize () with 8 -> "cqo" | 2 -> "cwd" | _ -> "cdq") []
   | 0x9c -> set "pushf" [] | 0x9d -> set "popf" [] | 0x9e -> set "sahf" [] | 0x9f -> set "lahf" []
   | 0xa4 | 0xa5 | 0xa6 | 0xa7 | 0xaa | 0xab | 0xac | 0xad | 0xae | 0xaf ->
     let s = if op land 1 = 0 then 1 else opsize () in
     let sp = size_ptr s in
     let acc = gpr s 0 in
     (match op lor 1 with
      | 0xa5 -> set "movs" [ sp ^ "es:[rdi]"; sp ^ "ds:[rsi]" ]
      | 0xa7 -> set "cmps" [ sp ^ "ds:[rsi]"; sp ^ "es:[rdi]" ]
      | 0xab -> set "stos" [ sp ^ "es:[rdi]"; acc ]
      | 0xad -> set "lods" [ acc; sp ^ "ds:[rsi]" ]
      | _ -> set "scas" [ acc; sp ^ "es:[rdi]" ])
   | 0xa8 -> set "test" [ "al"; ihex 1 (imm8 ()) ]
   | 0xa9 -> let s = opsize () in set "test" [ gpr s 0; ihex s (iz s) ]
   | _ when op >= 0xb0 && op < 0xb8 -> set "mov" [ gpr 1 ((op land 7) lor (if rex_b then 8 else 0)); ihex 1 (imm8 ()) ]
   | _ when op >= 0xb8 && op < 0xc0 ->
     let r = (op land 7) lor (if rex_b then 8 else 0) in
     if rex_w then set "movabs" [ gpr 8 r; hex64 (imm64 ()) ]
     else let s = opsize () in set "mov" [ gpr s r; ihex s (if s = 2 then imm16 () else imm32 ()) ]
   | 0xc0 | 0xc1 | 0xd0 | 0xd1 | 0xd2 | 0xd3 ->
     let s = if op land 1 = 0 then 1 else opsize () in
     let k = (get_modrm () lsr 3) land 7 in
     let a = e_op s in
     let c = if op < 0xd0 then hex64 (imm8 ()) else if op < 0xd2 then "1" else "cl" in
     set shifts.(k) [ a; c ]
   | 0xc2 -> set "ret" [ hex64 (imm16 ()) ]
   | 0xc3 -> set "ret" []
   | 0xc6 when (get_modrm () lsr 3) land 7 = 0 -> let a = e_op 1 in set "mov" [ a; ihex 1 (imm8 ()) ]
   | 0xc7 when (get_modrm () lsr 3) land 7 = 0 -> let s = opsize () in let a = e_op s in set "mov" [ a; ihex s (iz s) ]
   | 0xc9 -> set "leave" []
   | 0xcc -> set "int3" []
   | 0xcd -> set "int" [ hex64 (imm8 ()) ]
   | 0xe8 -> let d = Int64.to_int (simm32 ()) in set "call" [ addr_text syms (rel_target d) ]
   | 0xe9 -> let d = Int64.to_int (simm32 ()) in set "jmp" [ addr_text syms (rel_target d) ]
   | 0xeb -> let d = Int64.to_int (simm8 ()) in set "jmp" [ addr_text syms (rel_target d) ]
   | 0xf4 -> set "hlt" [] | 0xf5 -> set "cmc" [] | 0xf8 -> set "clc" [] | 0xf9 -> set "stc" []
   | 0xfc -> set "cld" [] | 0xfd -> set "std" []
   | 0xf6 | 0xf7 ->
     let s = if op = 0xf6 then 1 else opsize () in
     let k = (get_modrm () lsr 3) land 7 in
     let a = e_op s in
     (match k with
      | 0 -> set "test" [ a; ihex s (if s = 1 then imm8 () else iz s) ]
      | 2 -> set "not" [ a ] | 3 -> set "neg" [ a ] | 4 -> set "mul" [ a ] | 5 -> set "imul" [ a ]
      | 6 -> set "div" [ a ] | 7 -> set "idiv" [ a ] | _ -> raise Bad)
   | 0xfe ->
     (match (get_modrm () lsr 3) land 7 with
      | 0 -> set "inc" [ e_op 1 ] | 1 -> set "dec" [ e_op 1 ] | _ -> raise Bad)
   | 0xff ->
     (match (get_modrm () lsr 3) land 7 with
      | 0 -> let s = opsize () in set "inc" [ e_op s ]
      | 1 -> let s = opsize () in set "dec" [ e_op s ]
      | 2 -> set "call" [ e_op 8 ]
      | 4 -> set "jmp" [ e_op 8 ]
      | 6 -> let s = opsize64 () in set "push" [ e_op s ]
      | _ -> raise Bad)
   | 0x0f ->
     let op2 = byte () in
     (* mandatory prefix for SSE-style opcodes: the last of 66/f2/f3 *)
     let mand = match rep with Some r -> r | None -> if p66 then 0x66 else 0 in
     let use_mand () = if mand <> 0 then use mand in
     (match op2 with
      | 0x05 -> set "syscall" [] | 0x0b -> set "ud2" [] | 0x31 -> set "rdtsc" [] | 0xa2 -> set "cpuid" []
      | 0x1f when (get_modrm () lsr 3) land 7 = 0 -> let s = opsize () in set "nop" [ e_op s ]
      | 0x2a ->
        use_mand ();
        let s = if rex_w then 8 else 4 in
        let src = if is_reg () then gpr s ((get_modrm () land 7) lor (if rex_b then 8 else 0)) else size_ptr s ^ mem_text () in
        set (if mand = 0xf2 then "cvtsi2sd" else "cvtsi2ss") [ v_op (); src ]
      | 0x2c | 0x2d ->
        use_mand ();
        let sd = mand = 0xf2 in
        let s = if rex_w then 8 else 4 in
        let src = w_op (if sd then 8 else 4) in
        set ((if op2 = 0x2c then "cvtt" else "cvt") ^ (if sd then "sd2si" else "ss2si")) [ g_op s; src ]
      | 0x6e ->
        use_mand ();
        let s = if rex_w then 8 else 4 in
        set (if rex_w then "movq" else "movd") [ v_op (); e_op s ]
      | 0x7e when mand = 0x66 ->
        use_mand ();
        let s = if rex_w then 8 else 4 in
        let a = e_op s in set (if rex_w then "movq" else "movd") [ a; v_op () ]
      | 0x7e when mand = 0xf3 -> use_mand (); let a = w_op 8 in set "movq" [ v_op (); a ]
      | 0xd6 when mand = 0x66 -> use_mand (); let a = w_op 8 in set "movq" [ a; v_op () ]
      | 0x70 when mand = 0x66 -> use_mand (); let a = w_op 16 in let v = v_op () in set "pshufd" [ v; a; hex64 (imm8 ()) ]
      | 0xc6 -> use_mand (); let a = w_op 16 in let v = v_op () in
        set (if mand = 0x66 then "shufpd" else "shufps") [ v; a; hex64 (imm8 ()) ]
      | _ when op2 >= 0x40 && op2 < 0x50 ->
        let s = opsize () in let a = e_op s in set ("cmov" ^ cc_canon.(op2 land 15)) [ g_op s; a ]
      | _ when op2 >= 0x80 && op2 < 0x90 ->
        let d = Int64.to_int (simm32 ()) in set ("j" ^ cc_canon.(op2 land 15)) [ addr_text syms (rel_target d) ]
      | _ when op2 >= 0x90 && op2 < 0xa0 -> set ("set" ^ cc_canon.(op2 land 15)) [ e_op 1 ]
      | 0xa3 | 0xab | 0xb3 | 0xbb ->
        let s = opsize () in let a = e_op s in
        set (match op2 with 0xa3 -> "bt" | 0xab -> "bts" | 0xb3 -> "btr" | _ -> "btc") [ a; g_op s ]
      | 0xa4 | 0xa5 | 0xac | 0xad ->
        let s = opsize () in let a = e_op s in let g = g_op s in
        let c = if op2 land 1 = 0 then hex64 (imm8 ()) else "cl" in
        set (if op2 < 0xa8 then "shld" else "shrd") [ a; g; c ]
      | 0xae ->
        (match byte () with 0xf0 -> set "mfence" [] | 0xe8 -> set "lfence" [] | 0xf8 -> set "sfence" [] | _ -> raise Bad)
      | 0xaf -> let s = opsize () in let a = e_op s in set "imul" [ g_op s; a ]
      | 0xb0 -> let a = e_op 1 in set "cmpxchg" [ a; g_op 1 ]
      | 0xb1 -> let s = opsize () in let a = e_op s in set "cmpxchg" [ a; g_op s ]
      | 0xc0 -> let a = e_op 1 in set "xadd" [ a; g_op 1 ]
      | 0xc1 -> let s = opsize () in let a = e_op s in set "xadd" [ a; g_op s ]
      | 0xb6 | 0xb7 | 0xbe | 0xbf ->
        let s = opsize () in let a = e_op (if op2 land 1 = 0 then 1 else 2) in
        set (if op2 < 0xb8 then "movzx" else "movsx") [ g_op s; a ]
      | 0xb8 when rep = Some 0xf3 -> use 0xf3; let s = opsize () in let a = e_op s in set "popcnt" [ g_op s; a ]
      | (0xbc | 0xbd) when rep = Some 0xf3 ->
        use 0xf3; let s = opsize () in let a = e_op s in set (if op2 = 0xbc then "tzcnt" else "lzcnt") [ g_op s; a ]
      | 0xbc | 0xbd -> let s = opsize () in let a = e_op s in set (if op2 = 0xbc then "bsf" else "bsr") [ g_op s; a ]
      | 0xba ->
        let k = (get_modrm () lsr 3) land 7 in
        if k < 4 then raise Bad;
        let s = opsize () in let a = e_op s in
        set [| "bt"; "bts"; "btr"; "btc" |].(k - 4) [ a; hex64 (imm8 ()) ]
      | _ when op2 >= 0xc8 && op2 < 0xd0 ->
        set "bswap" [ gpr (if rex_w then 8 else 4) ((op2 land 7) lor (if rex_b then 8 else 0)) ]
      | _ ->
        (match Hashtbl.find_opt sse_table (mand, op2) with
         | Some (name, msz, store) ->
           use_mand ();
           let a = w_op msz in
           set name (if store then [ a; v_op () ] else [ v_op (); a ])
         | None -> raise Bad))
   | _ -> raise Bad);
  (* ---- prefix names that objdump prints ---- *)
  let string_op = String.length !mn = 4 && List.mem !mn [ "movs"; "cmps"; "stos"; "lods"; "scas" ] in
  let pnames = List.filter_map (fun (i, b) ->
      if Hashtbl.mem used i then None
      else match b with
        | 0xf0 -> Some "lock"
        | 0xf3 -> Some (if string_op && (!mn = "movs" || !mn = "stos" || !mn = "lods") then "rep" else "repz")
        | 0xf2 -> Some "repnz"
        | 0x66 -> Some "data16" | 0x67 -> Some "addr32"
        | 0x2e -> Some "cs" | 0x3e -> Some "ds" | 0x26 -> Some "es" | 0x36 -> Some "ss"
        | _ -> None) prefixes in
  (* a 66 prefix that was consumed only as operand size by the last 66 *)
  let head = String.concat " " (pnames @ [ !mn ]) in
  let text =
    if !ops = [] then head
    else begin
      let pad = if String.length head < 6 then String.make (6 - String.length head) ' ' else "" in
      head ^ pad ^ " " ^ String.concat "," !ops
    end in
  let text = match !rip_target with
    | Some d -> text ^ "        # " ^ addr_text syms (vma + (!p - pos) + Int64.to_int d)
    | None -> text in
  { len = !p - pos; text }

(* ---------- objdump-style listing ---------- *)

let format_bytes code pos len =
  String.concat "" (List.init len (fun i -> Printf.sprintf "%02x " (Char.code code.[pos + i])))

(* objdump strips leading zeros in groups of four, based on the section end *)
let addr_formatter end_vma =
  let full = Printf.sprintf "%016Lx" (Int64.of_int end_vma) in
  let zeros = ref 0 in
  while !zeros < 16 && full.[!zeros] = '0' do incr zeros done;
  let skip = min (!zeros land (lnot 3)) 12 in
  fun a ->
    let s = Bytes.of_string (Printf.sprintf "%016Lx" (Int64.of_int a)) in
    let i = ref skip in
    while !i < 15 && Bytes.get s !i = '0' do Bytes.set s !i ' '; incr i done;
    Bytes.sub_string s skip (16 - skip)

(* objdump.c disassemble_bytes: zero runs become "...", bounded by stop *)
let disassemble_bytes b ~syms ~fmt code vma start stop =
  let n = String.length code in
  let pos = ref start in
  while !pos < stop do
    let z = ref !pos in
    while !z < stop && !z < n && code.[!z] = '\000' do incr z done;
    let run = !z - !pos in
    if run >= 8 || (!z = stop && run < 3 && run > 0) then begin
      Buffer.add_string b "\t...\n";
      let z = if !z <> stop then !pos + (run land (lnot 3)) else !z in
      pos := z
    end else begin
      let a = vma + !pos in
      let ins = try decode syms code !pos a with Bad -> { len = 1; text = "(bad)" } in
      let first = min ins.len 7 in
      Printf.bprintf b "%s:\t%-21s\t%s\n" (fmt a) (format_bytes code !pos first) ins.text;
      let k = ref first in
      while !k < ins.len do
        let m = min 7 (ins.len - !k) in
        Printf.bprintf b "%s:\t%s\n" (fmt (a + !k)) (format_bytes code (!pos + !k) m);
        k := !k + m
      done;
      pos := !pos + ins.len
    end
  done

(* objdump.c disassemble_section: one region per symbol *)
let disassemble_section ~(syms : symtab) ~(secname : string) (code : string) (vma : int) : string =
  let b = Buffer.create 4096 in
  let size = String.length code in
  let fmt = addr_formatter (vma + size) in
  let sym = ref (find_symbol ~require_sec:true syms vma) in
  let off = ref 0 in
  while !off < size do
    let addr = vma + !off in
    Printf.bprintf b "\n%016Lx %s:\n" (Int64.of_int addr)
      (match !sym with
       | Some s -> sym_suffix s addr
       | None -> if !off > 0 then Printf.sprintf "<%s+0x%x>" secname !off else Printf.sprintf "<%s>" secname);
    let nextsym = match !sym with
      | Some s when ult addr s.value -> Some s
      | None -> None
      | Some s ->
        let r = ref None in
        Array.iter (fun x -> if !r = None && x.sec = syms.cur_sec && ult s.value x.value then r := Some x) syms.all;
        !r in
    let nextstop = match !sym, nextsym with
      | Some s, _ when ult addr s.value -> s.value - vma
      | _, None -> size
      | _, Some x -> x.value - vma in
    let nextstop = if nextstop > size || nextstop <= !off then size else nextstop in
    disassemble_bytes b ~syms ~fmt code vma !off nextstop;
    off := nextstop;
    sym := nextsym
  done;
  Buffer.contents b

let disassemble_elf (f : string) : string =
  let secs = Elf.read_sections f in
  let raw = Elf.read_symbols f secs in
  let reloc = Elf.get_u16 f 16 = 1 in
  (* objdump drops section, file and undefined symbols *)
  let all = Array.to_list raw |> List.filter_map (fun (n, v, shndx, info) ->
      let ty = info land 0xf in
      if n = "" || ty = 3 || ty = 4 || shndx = 0 || (shndx >= 0xff00 && shndx <> 0xfff1) then None
      else Some { value = v; name = n; sec = shndx; global = info lsr 4 <> 0 }) in
  let b = Buffer.create 8192 in
  let shoff = Int64.to_int (Elf.get_u64 f 0x28) in
  Array.iteri (fun idx s ->
      let flags = Int64.to_int (Elf.get_u64 f (shoff + 64 * idx + 8)) in
      if s.Elf.rtype = 1 && flags land 4 <> 0 && s.Elf.rsize > 0 then begin
        let syms = make_symtab all ~cur_sec:idx ~sec_lo:s.Elf.raddr ~sec_hi:(s.Elf.raddr + s.Elf.rsize) ~reloc in
        Printf.bprintf b "\nDisassembly of section %s:\n" s.Elf.rname;
        Buffer.add_string b (disassemble_section ~syms ~secname:s.Elf.rname s.Elf.rbytes s.Elf.raddr)
      end) secs;
  Buffer.contents b
