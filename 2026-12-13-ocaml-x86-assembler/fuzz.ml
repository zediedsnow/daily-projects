(* Differential fuzzer: random Intel-syntax programs are assembled by anvil
   and by GNU as; every section's bytes and every relocation must match.
   The disassembler is checked against objdump on the same programs. *)
open Types

let rng = ref (Random.State.make [| 42 |])
let rint n = Random.State.int !rng n
let pick a = a.(rint (Array.length a))
let chance p = Random.State.float !rng 1.0 < p
let r64 () = Random.State.bits64 !rng

let tmpdir = Filename.concat (Filename.get_temp_dir_name ()) (Printf.sprintf "anvil-fuzz-%d" (Unix.getpid ()))
let () = if not (Sys.file_exists tmpdir) then Unix.mkdir tmpdir 0o755

let read_file path =
  let ic = open_in_bin path in
  let s = really_input_string ic (in_channel_length ic) in close_in ic; s
let write_file path s = let oc = open_out_bin path in output_string oc s; close_out oc

(* ---------- random operands ---------- *)

let gp size n = match size with
  | 8 -> names64.(n) | 4 -> names32.(n) | 2 -> names16.(n) | _ -> names8.(n)
let rreg size = gp size (rint 16)
let rlow size = gp size (rint 8)

let num_text v =
  (* print a value in decimal or hex, as gas would accept it *)
  if Int64.compare v 0L < 0 then
    (if chance 0.5 then Printf.sprintf "%Ld" v else Printf.sprintf "-0x%Lx" (Int64.neg v))
  else if chance 0.5 then Printf.sprintf "%Ld" v else Printf.sprintf "0x%Lx" v

let edge = [| 0L; 1L; 2L; -1L; 127L; 128L; -128L; -129L; 255L; 256L; 0x7fffL; 0x8000L; -0x8000L;
              0xffffL; 0x10000L; 0x7fffffffL; -0x80000000L; 0x12345678L; -0x7ffffff0L |]

let rand_in lo hi =
  (* uniform-ish in [lo, hi] using int64 *)
  let span = Int64.sub hi lo in
  if Int64.compare span 0L <= 0 then lo
  else Int64.add lo (Int64.unsigned_rem (r64 ()) (Int64.add span 1L))

let imm_range size = match size with
  | 1 -> -128L, 255L | 2 -> -32768L, 65535L | 4 -> -2147483648L, 4294967295L
  | _ -> -2147483648L, 2147483647L

let rimm size =
  let lo, hi = imm_range size in
  let v =
    if chance 0.4 then begin
      let e = pick edge in
      if Int64.compare e lo >= 0 && Int64.compare e hi <= 0 then e else rand_in lo hi
    end else if chance 0.5 then rand_in (-200L) 200L |> fun v -> if Int64.compare v lo < 0 then lo else v
    else rand_in lo hi in
  num_text v

let ptr = function 1 -> "byte ptr " | 2 -> "word ptr " | 4 -> "dword ptr " | 8 -> "qword ptr "
                  | _ -> "xmmword ptr "

let symbols = [| "ext"; "ext2"; "gfun"; "lbl"; "dat"; "gdat" |]

let rdisp () =
  match rint 9 with
  | 0 | 1 -> None
  | 2 | 3 -> Some (num_text (rand_in (-128L) 127L))
  | 4 -> Some (num_text (pick [| 127L; 128L; -128L; -129L; 0L; 0x7fffffffL; -0x80000000L |]))
  | 5 -> Some (num_text (rand_in (-0x80000000L) 0x7fffffffL))
  | 6 -> Some (pick symbols)
  | 7 -> let k = rint 300 - 100 in
    Some (if k < 0 then Printf.sprintf "%s%d" (pick symbols) k else Printf.sprintf "%s+%d" (pick symbols) k)
  | _ -> Some (num_text (rand_in (-1000L) 1000L))

let rmem ?(allow_rip = true) ?(low = false) size_kw =
  let reg () = if low then rint 8 else rint 16 in
  let body =
    if allow_rip && chance 0.1 then
      (match rdisp () with
       | None -> "rip"
       | Some d -> if d.[0] = '-' then "rip" ^ d else "rip+" ^ d)
    else begin
      let base = if chance 0.85 then Some (reg ()) else None in
      let index = if chance 0.45 then (let r = reg () in if r = 4 then None else Some (r, pick [| 1; 2; 4; 8 |])) else None in
      let disp = rdisp () in
      let parts = (match base with Some r -> [ names64.(r) ] | None -> [])
                  @ (match index with Some (r, s) -> [ Printf.sprintf "%s*%d" names64.(r) s ] | None -> []) in
      let parts = if parts = [] && disp = None then [ "0x1000" ] else parts in
      let s = String.concat "+" parts in
      match disp with
      | None -> s
      | Some d when s = "" -> d
      | Some d -> if d.[0] = '-' then s ^ d else s ^ "+" ^ d
    end in
  (match size_kw with Some s -> ptr s | None -> "") ^ "[" ^ body ^ "]"

let sizes = [| 1; 2; 4; 8 |]
let sizes_no8 = [| 2; 4; 8 |]

(* random r/m operand of a given size; [mem_ptr] forces the size keyword *)
let rrm ?(force_ptr = false) size =
  if chance 0.5 then rreg size
  else rmem (if force_ptr || chance 0.5 then Some size else None)

let alu = [| "add"; "or"; "adc"; "sbb"; "and"; "sub"; "xor"; "cmp" |]
let shifts = [| "rol"; "ror"; "rcl"; "rcr"; "shl"; "sal"; "shr"; "sar" |]
let ccs = [| "o"; "no"; "b"; "ae"; "e"; "ne"; "be"; "a"; "s"; "ns"; "p"; "np"; "l"; "ge"; "le"; "g";
             "c"; "nae"; "nb"; "nc"; "z"; "nz"; "na"; "nbe"; "pe"; "po"; "nge"; "nl"; "ng"; "nle" |]
let xmm () = Printf.sprintf "xmm%d" (rint 16)
let sse_ops = Array.of_list (List.map fst Encode.sse)

let high8 () = pick [| "ah"; "ch"; "dh"; "bh" |]

let rinsn () =
  match rint 40 with
  | 0 | 1 | 2 | 3 ->
    let m = pick alu and s = pick sizes in
    (match rint 3 with
     | 0 -> Printf.sprintf "%s %s, %s" m (rrm s) (rreg s)
     | 1 -> Printf.sprintf "%s %s, %s" m (rreg s) (rmem (if chance 0.5 then Some s else None))
     | _ -> Printf.sprintf "%s %s, %s" m (rrm ~force_ptr:true s) (rimm s))
  | 4 | 5 | 6 ->
    let s = pick sizes in
    (match rint 4 with
     | 0 -> Printf.sprintf "mov %s, %s" (rrm s) (rreg s)
     | 1 -> Printf.sprintf "mov %s, %s" (rreg s) (rmem (if chance 0.5 then Some s else None))
     | 2 -> Printf.sprintf "mov %s, %s" (rmem (Some s)) (rimm s)
     | _ ->
       if s = 8 then Printf.sprintf "mov %s, %s" (rreg 8)
           (if chance 0.5 then rimm 8 else num_text (if chance 0.5 then r64 () else rand_in 0L 0xffffffffffL))
       else Printf.sprintf "mov %s, %s" (rreg s) (rimm s))
  | 7 ->
    let s = pick sizes in
    (match rint 3 with
     | 0 -> Printf.sprintf "test %s, %s" (rrm s) (rreg s)
     | 1 -> Printf.sprintf "test %s, %s" (rreg s) (rmem None)
     | _ -> Printf.sprintf "test %s, %s" (rrm ~force_ptr:true s) (rimm s))
  | 8 ->
    let s = pick sizes in
    (match rint 3 with
     | 0 -> Printf.sprintf "xchg %s, %s" (rreg s) (rreg s)
     | 1 -> Printf.sprintf "xchg %s, %s" (gp s 0) (rreg s)
     | _ -> if chance 0.5 then Printf.sprintf "xchg %s, %s" (rmem None) (rreg s)
       else Printf.sprintf "xchg %s, %s" (rreg s) (rmem None))
  | 9 -> Printf.sprintf "%s %s" (pick [| "inc"; "dec"; "not"; "neg"; "mul"; "div"; "idiv"; "imul" |])
           (rrm ~force_ptr:true (pick sizes))
  | 10 ->
    let s = pick sizes_no8 in
    (match rint 3 with
     | 0 -> Printf.sprintf "imul %s, %s" (rreg s) (rrm s)
     | 1 -> Printf.sprintf "imul %s, %s, %s" (rreg s) (rrm s) (rimm s)
     | _ -> Printf.sprintf "imul %s, %s" (rreg s) (rimm s))
  | 11 | 12 ->
    let s = pick sizes and m = pick shifts in
    (match rint 3 with
     | 0 -> Printf.sprintf "%s %s, 1" m (rrm ~force_ptr:true s)
     | 1 -> Printf.sprintf "%s %s, cl" m (rrm ~force_ptr:true s)
     | _ -> Printf.sprintf "%s %s, %d" m (rrm ~force_ptr:true s) (rint 256))
  | 13 ->
    (match rint 6 with
     | 0 -> Printf.sprintf "push %s" (rreg (pick [| 8; 2 |]))
     | 1 -> Printf.sprintf "pop %s" (rreg (pick [| 8; 2 |]))
     | 2 -> Printf.sprintf "push %s" (rimm 8)
     | 3 -> Printf.sprintf "push %s" (rmem (Some (pick [| 8; 2 |])))
     | 4 -> Printf.sprintf "pop %s" (rmem (Some (pick [| 8; 2 |])))
     | _ -> Printf.sprintf "push offset %s" (pick symbols))
  | 14 -> Printf.sprintf "lea %s, %s" (rreg (pick sizes_no8)) (rmem None)
  | 15 ->
    let d = pick sizes_no8 in
    let s = if d = 2 then 1 else pick [| 1; 2 |] in
    Printf.sprintf "%s %s, %s" (pick [| "movzx"; "movsx" |]) (rreg d) (rrm ~force_ptr:true s)
  | 16 -> Printf.sprintf "movsxd %s, %s" (rreg 8) (if chance 0.5 then rreg 4 else rmem (Some 4))
  | 17 -> Printf.sprintf "set%s %s" (pick ccs) (rrm ~force_ptr:true 1)
  | 18 -> let s = pick sizes_no8 in Printf.sprintf "cmov%s %s, %s" (pick ccs) (rreg s) (rrm s)
  | 19 ->
    let s = pick sizes_no8 and m = pick [| "bt"; "bts"; "btr"; "btc" |] in
    if chance 0.5 then Printf.sprintf "%s %s, %s" m (rrm s) (rreg s)
    else Printf.sprintf "%s %s, %d" m (rrm ~force_ptr:true s) (rint 256)
  | 20 -> let s = pick sizes_no8 in
    Printf.sprintf "%s %s, %s" (pick [| "bsf"; "bsr"; "popcnt"; "tzcnt"; "lzcnt" |]) (rreg s) (rrm s)
  | 21 -> Printf.sprintf "bswap %s" (rreg (pick [| 4; 8 |]))
  | 22 -> let s = pick sizes in
    Printf.sprintf "%s %s, %s" (pick [| "xadd"; "cmpxchg" |])
      (if chance 0.3 then rreg s else rmem None) (rreg s)
  | 23 -> let s = pick sizes_no8 in
    Printf.sprintf "%s %s, %s, %s" (pick [| "shld"; "shrd" |]) (rrm s) (rreg s)
      (if chance 0.5 then "cl" else string_of_int (rint 256))
  | 24 -> Printf.sprintf "%s %s" (pick [| "jmp"; "call" |]) (if chance 0.5 then rreg 8 else rmem (Some 8))
  | 25 ->
    pick [| "ret"; "leave"; "nop"; "hlt"; "int3"; "syscall"; "cpuid"; "rdtsc"; "ud2"; "pause"; "clc"; "stc";
            "cmc"; "cld"; "std"; "cbw"; "cwde"; "cdqe"; "cwd"; "cdq"; "cqo"; "sahf"; "lahf"; "pushfq"; "popfq";
            "mfence"; "lfence"; "sfence" |]
  | 26 ->
    let ops = [| "movs"; "stos"; "lods"; "scas"; "cmps" |] in
    let o = pick ops in
    let pre = match o with
      | "scas" | "cmps" -> pick [| ""; "repe "; "repne "; "repz "; "repnz " |]
      | _ -> pick [| ""; "rep " |] in
    pre ^ o ^ pick [| "b"; "w"; "d"; "q" |]
  | 27 -> (match rint 3 with
      | 0 -> Printf.sprintf "ret %d" (rint 65536)
      | 1 -> Printf.sprintf "int %d" (rint 256)
      | _ -> Printf.sprintf "nop %s" (rrm ~force_ptr:true (pick sizes_no8)))
  | 28 | 29 | 30 | 31 ->
    let m = pick sse_ops in
    let _, _, st, msz = List.assoc m Encode.sse in
    if st <> None && chance 0.3 then Printf.sprintf "%s %s, %s" m (rmem (if chance 0.5 then Some msz else None)) (xmm ())
    else Printf.sprintf "%s %s, %s" m (xmm ()) (if chance 0.5 then xmm () else rmem (if chance 0.5 then Some msz else None))
  | 32 ->
    let m = pick [| "cvtsi2sd"; "cvtsi2ss" |] in
    let s = pick [| 4; 8 |] in
    Printf.sprintf "%s %s, %s" m (xmm ()) (if chance 0.5 then rreg s else rmem (Some s))
  | 33 ->
    let m = pick [| "cvttsd2si"; "cvtsd2si"; "cvttss2si"; "cvtss2si" |] in
    let ms = if m.[String.length m - 4] = 'd' then 8 else 4 in
    Printf.sprintf "%s %s, %s" m (rreg (pick [| 4; 8 |])) (if chance 0.5 then xmm () else rmem (if chance 0.5 then Some ms else None))
  | 34 ->
    (match rint 6 with
     | 0 -> Printf.sprintf "movq %s, %s" (xmm ()) (rreg 8)
     | 1 -> Printf.sprintf "movq %s, %s" (rreg 8) (xmm ())
     | 2 -> Printf.sprintf "movq %s, %s" (xmm ()) (if chance 0.5 then xmm () else rmem (Some 8))
     | 3 -> Printf.sprintf "movq %s, %s" (rmem (Some 8)) (xmm ())
     | 4 -> Printf.sprintf "movd %s, %s" (xmm ()) (if chance 0.5 then rreg 4 else rmem (Some 4))
     | _ -> Printf.sprintf "movd %s, %s" (if chance 0.5 then rreg 4 else rmem (Some 4)) (xmm ()))
  | 35 ->
    (match rint 3 with
     | 0 -> Printf.sprintf "pshufd %s, %s, %d" (xmm ()) (if chance 0.5 then xmm () else rmem None) (rint 256)
     | 1 -> Printf.sprintf "shufpd %s, %s, %d" (xmm ()) (if chance 0.5 then xmm () else rmem None) (rint 256)
     | _ -> Printf.sprintf "shufps %s, %s, %d" (xmm ()) (if chance 0.5 then xmm () else rmem None) (rint 256))
  | 36 ->
    (* legacy high-byte registers, only with operands that need no REX *)
    let other () = if chance 0.5 then pick [| "al"; "cl"; "dl"; "bl"; "ah"; "ch"; "dh"; "bh" |]
      else rmem ~allow_rip:false ~low:true None in
    (match rint 4 with
     | 0 -> Printf.sprintf "%s %s, %s" (pick alu) (high8 ()) (other ())
     | 1 -> Printf.sprintf "mov %s, %s" (other ()) (high8 ())
     | 2 -> Printf.sprintf "%s %s, %s" (pick [| "movzx"; "movsx" |]) (rlow (pick [| 2; 4 |])) (high8 ())
     | _ -> Printf.sprintf "mov %s, %s" (high8 ()) (rimm 1))
  | 37 -> Printf.sprintf "movabs %s, %s" (rreg 8) (if chance 0.3 then "offset " ^ pick symbols else num_text (r64 ()))
  | 38 -> Printf.sprintf "%s %s, offset %s" (pick [| "mov"; "add"; "cmp" |]) (rreg (pick [| 4; 8 |])) (pick symbols)
  | _ ->
    (match rint 3 with
     | 0 -> Printf.sprintf "lock %s %s, %s" (pick [| "add"; "or"; "and"; "sub"; "xor"; "adc"; "sbb"; "xadd"; "cmpxchg"; "xchg" |])
              (rmem None) (rreg (pick sizes))
     | 1 -> Printf.sprintf "lock %s %s" (pick [| "inc"; "dec"; "not"; "neg" |]) (rmem (Some (pick sizes)))
     | _ -> Printf.sprintf "lock %s %s, %d" (pick [| "bts"; "btr"; "btc" |]) (rmem (Some (pick sizes_no8))) (rint 256))

(* ---------- comparison ---------- *)

let sh cmd = Sys.command cmd = 0

let gas_assemble src =
  let s = Filename.concat tmpdir "g.s" and o = Filename.concat tmpdir "g.o" and e = Filename.concat tmpdir "g.err" in
  write_file s src;
  let ok = sh (Printf.sprintf "as --64 -o %s %s 2> %s" o s e) in
  let err = read_file e in
  if ok && err = "" then Ok (read_file o) else Error err

let sections_of f =
  Elf.read_sections f |> Array.to_list
  |> List.filter (fun s -> s.Elf.rtype = 1 || s.Elf.rtype = 8)
  |> List.map (fun s -> s.Elf.rname, s.Elf.rsize, s.Elf.rbytes)
  |> List.filter (fun (_, sz, _) -> sz > 0)
  |> List.sort compare

let hex s = String.concat " " (List.init (String.length s) (fun i -> Printf.sprintf "%02x" (Char.code s.[i])))

let compare_objects mine gas =
  let sm = sections_of mine and sg = sections_of gas in
  let rm = Elf.read_relocs mine and rg = Elf.read_relocs gas in
  if sm <> sg then Some "section contents differ"
  else if rm <> rg then begin
    let show (s, o, t, n, a) = Printf.sprintf "%s+0x%x type %d %s%+Ld" s o t n a in
    let rec first = function
      | a :: x, b :: y -> if a = b then first (x, y) else Printf.sprintf "mine %s / gas %s" (show a) (show b)
      | a :: _, [] -> "extra " ^ show a | [], b :: _ -> "missing " ^ show b | [], [] -> "?" in
    Some ("relocations differ: " ^ first (rm, rg))
  end else None

(* find the first instruction whose encoding differs (single-instruction mode) *)
let explain_insn lines =
  List.find_map (fun l ->
      let src = ".intel_syntax noprefix\n" ^ l ^ "\n" in
      let mine = try Some (Elf.write_object (Asm.assemble src)) with Error _ -> None in
      match mine, gas_assemble src with
      | Some m, Ok g ->
        (match compare_objects m g with
         | None -> None
         | Some why ->
           let t f = match List.find_opt (fun (n, _, _) -> n = ".text") (sections_of f) with
             | Some (_, _, b) -> hex b | None -> "" in
           Some (Printf.sprintf "%s\n    anvil: %s\n    gas:   %s\n    (%s)" l (t m) (t g) why))
      | None, Ok g -> Some (Printf.sprintf "%s\n    anvil rejects, gas: %s" l
                              (match List.find_opt (fun (n, _, _) -> n = ".text") (sections_of g) with Some (_, _, b) -> hex b | None -> ""))
      | Some _, Error e -> Some (Printf.sprintf "%s\n    gas rejects: %s" l e)
      | None, Error _ -> None) lines

let header = ".intel_syntax noprefix\n.globl gfun\n.globl gdat\n.text\ngfun: nop\nlbl: nop\n"
let footer = ".data\ndat: .quad 0\ngdat: .quad 0\n"

let run_insn_mode iters per =
  let total = ref 0 and failures = ref 0 and gas_rej = ref 0 in
  for it = 1 to iters do
    let lines = List.init per (fun _ -> rinsn ()) in
    let src = header ^ String.concat "\n" lines ^ "\n" ^ footer in
    (match gas_assemble src with
     | Error _ -> incr gas_rej;
       (match explain_insn lines with Some m -> Printf.printf "GAS REJECT: %s\n%!" m | None -> ())
     | Ok g ->
       let mine = try Ok (Elf.write_object (Asm.assemble src)) with Error m -> Error m in
       (match mine with
        | Error m -> incr failures; Printf.printf "ANVIL ERROR: %s\n%!" m;
          (match explain_insn lines with Some m -> Printf.printf "  %s\n%!" m | None -> ())
        | Ok m ->
          match compare_objects m g with
          | None -> total := !total + per
          | Some why -> incr failures; Printf.printf "MISMATCH (%s)\n%!" why;
            (match explain_insn lines with Some m -> Printf.printf "  %s\n%!" m | None -> ())));
    if it mod 50 = 0 then Printf.printf "  %d batches, %d instructions identical, %d failing batches\n%!" it !total !failures
  done;
  Printf.printf "insn mode: %d instructions byte-identical to GNU as (incl. relocations); %d failing batches; %d gas rejections\n%!"
    !total !failures !gas_rej;
  !failures = 0 && !gas_rej = 0

(* ---------- whole programs: labels, relaxation, alignment, data ---------- *)

let code_data_ok = ref true   (* allow raw data bytes inside .text *)

let dlabel = ref 0

let rprog () =
  let nl = 3 + rint 25 in
  let lab i = Printf.sprintf "L%d" i in
  let b = Buffer.create 4096 in
  let add fmt = Printf.ksprintf (fun s -> Buffer.add_string b s; Buffer.add_char b '\n') fmt in
  add ".intel_syntax noprefix";
  add ".equ VAL1, %d" (rint 300 - 100);
  add ".set VAL2, VAL1*3+%d" (rint 50);
  add "SZ = 0x%x" (rint 0x10000);
  for i = 0 to nl - 1 do if chance 0.25 then add ".globl %s" (lab i) done;
  add ".globl gfun"; add ".globl gdat";
  add ".text";
  add "gfun: nop";
  add "lbl: nop";
  (* place labels at random points among the text statements *)
  let nstmt = 20 + rint 200 in
  let pos = Array.init nl (fun _ -> rint (nstmt + 1)) in
  let num_defined = ref 0 in
  let any_label () = lab (rint nl) in
  let jmp_target () =
    if chance 0.08 then pick [| "ext"; "gfun"; "lbl" |]
    else if chance 0.15 && !num_defined > 0 then "1b"
    else if chance 0.1 then "1f"
    else any_label () in
  let need_1f = ref false in
  for k = 0 to nstmt do
    Array.iteri (fun i p -> if p = k then add "%s:" (lab i)) pos;
    if k < nstmt then begin
      match rint 30 with
      | 0 | 1 | 2 | 3 | 4 | 5 | 6 ->
        let t = jmp_target () in
        if t = "1f" then need_1f := true;
        if chance 0.4 then add "jmp %s" t else add "j%s %s" (pick ccs) t
      | 7 -> add "call %s" (if chance 0.5 then any_label () else pick [| "ext"; "gfun"; "lbl" |])
      | 8 -> add "1:"; incr num_defined; need_1f := false
      | 9 -> add ".p2align %d%s" (rint 6) (if chance 0.3 then Printf.sprintf ",,%d" (rint 16) else "")
      | 10 -> add "%s %d%s" (pick [| ".balign"; ".align" |]) (1 lsl rint 6)
                (if chance 0.3 then Printf.sprintf ",0x%x" (pick (if !code_data_ok then [| 0x90; 0xcc; 0 |] else [| 0x90; 0xcc |])) else "")
      | 11 when !code_data_ok -> add ".skip %d%s" (1 + rint 120) (if chance 0.5 then ", 0xcc" else "")
      | 11 ->
        (* zero runs that objdump turns into "..." and that end on an
           instruction boundary: >= 8 bytes in multiples of 4, or 1-2
           bytes right before a label *)
        (match rint 3 with
         | 0 -> add ".skip %d" (8 + 4 * rint 20)
         | 1 -> add ".skip %d" (1 + rint 2); add "Z%d:" (rint 1000000)
         | _ -> add ".skip %d, 0xcc" (1 + rint 120))
      | 12 when !code_data_ok -> add ".byte %d, %d" (rint 256) (rint 256)
      | 12 -> add ".byte 0x90, 0xcc"
      | 13 -> add "lea %s, [rip+%s%s]" (rreg 8) (any_label ()) (if chance 0.3 then Printf.sprintf "+%d" (rint 64) else "")
      | 14 -> add "mov %s, %s - %s" (rreg 4) (any_label ()) (any_label ())
      | 15 when !code_data_ok -> add ".long %s - %s" (any_label ()) (any_label ())
      | 15 -> add ".skip %d, 0xcc" (1 + rint 12)
      | 16 -> add "mov eax, VAL%d" (1 + rint 2)
      | 17 -> add "add %s, VAL%d" (rreg (pick [| 4; 8 |])) (1 + rint 2)
      | 18 -> add "mov %s, [rip+%s]" (rreg 8) (pick [| "dat"; "gdat"; "d2"; "ext"; "ro1" |])
      | 19 -> add "cmp %s, SZ" (rreg 4)
      | _ -> add "%s" (rinsn ())
    end
  done;
  if !need_1f then add "1:";
  add "ret";
  add ".data";
  add "dat: .quad 0";
  add "gdat: .quad %s" (any_label ());
  let nd = rint 20 in
  for _ = 1 to nd do
    match rint 12 with
    | 0 -> add ".byte %d" (rint 256)
    | 1 -> add ".short %d, %d" (rint 65536) (rint 65536)
    | 2 -> add ".long %s" (pick [| any_label (); "dat"; "ext"; "VAL1"; "0x12345678" |])
    | 3 -> add ".quad %s%s" (pick [| any_label (); "dat"; "ext"; "gfun"; "gdat" |]) (if chance 0.5 then Printf.sprintf "+%d" (rint 100) else "")
    | 4 -> add ".ascii \"%s\"" (String.init (rint 10) (fun _ -> Char.chr (97 + rint 26)))
    | 5 -> add ".asciz \"x\\n\\t%d\"" (rint 1000)
    | 6 -> add ".p2align %d" (rint 4)
    | 7 -> add ".zero %d" (1 + rint 20)
    | 8 -> add ".long %s - %s" (any_label ()) (any_label ())
    | 9 -> add ".long ext - ."
    | 10 -> add ".quad %s - ." (pick [| any_label (); "gfun" |])
    | _ -> incr dlabel; add "dq%d: .quad VAL2" !dlabel
  done;
  add "d2: .long 7";
  add ".section .rodata";
  add "ro1: .quad %s, %s" (any_label ()) (any_label ());
  add ".bss";
  add "buf: .zero %d" (1 + rint 4096);
  add ".skip 16";
  Buffer.contents b

let run_prog_mode iters =
  let ok = ref 0 and failures = ref 0 and gas_rej = ref 0 and anvil_rej = ref 0 in
  for it = 1 to iters do
    let src = rprog () in
    let mine = try Ok (Elf.write_object (Asm.assemble src)) with Error m -> Error m in
    (match gas_assemble src, mine with
     | Error e, Error m -> incr gas_rej;   (* e.g. duplicate d-labels: both reject *)
       if Sys.getenv_opt "FUZZ_VERBOSE" <> None then Printf.printf "both reject: anvil: %s | gas: %s\n%!" m e
     | Error e, Ok _ -> incr failures; Printf.printf "gas rejects but anvil accepts:\n%s\n%!" e;
       write_file (Printf.sprintf "%s/fail%d.s" tmpdir it) src
     | Ok _, Error m -> incr anvil_rej; incr failures; Printf.printf "anvil rejects: %s\n%!" m;
       write_file (Printf.sprintf "%s/fail%d.s" tmpdir it) src
     | Ok g, Ok m ->
       (match compare_objects m g with
        | None -> incr ok
        | Some why ->
          incr failures;
          let f = Printf.sprintf "%s/fail%d.s" tmpdir it in
          write_file f src; Printf.printf "MISMATCH %s: %s\n%!" f why));
    if it mod 200 = 0 then Printf.printf "  %d programs, %d identical, %d failures\n%!" it !ok !failures
  done;
  Printf.printf "prog mode: %d/%d random programs identical to GNU as (all sections + relocations); %d both-rejected\n%!"
    !ok iters !gas_rej;
  !failures = 0

(* ---------- disassembler vs objdump ---------- *)

let norm_lines s =
  String.split_on_char '\n' s
  |> List.map (fun l -> let n = ref (String.length l) in
                while !n > 0 && (l.[!n - 1] = ' ' || l.[!n - 1] = '\t') do decr n done; String.sub l 0 !n)
  |> List.filter (fun l -> l <> "")

let after_disasm_header lines =
  let rec go = function
    | [] -> []
    | l :: r when starts_with "Disassembly of section" l -> l :: r
    | _ :: r -> go r in go lines

let objdump_text obj =
  let o = Filename.concat tmpdir "d.o" and t = Filename.concat tmpdir "d.txt" in
  write_file o obj;
  ignore (Sys.command (Printf.sprintf "objdump -d -M intel %s > %s" o t));
  read_file t

let compare_disasm obj =
  let theirs = after_disasm_header (norm_lines (objdump_text obj)) in
  let mine = after_disasm_header (norm_lines (Disasm.disassemble_elf obj)) in
  let rec go a b = match a, b with
    | [], [] -> None
    | x :: a, y :: b -> if x = y then go a b else Some (x, y)
    | x :: _, [] -> Some (x, "<end>") | [], y :: _ -> Some ("<end>", y) in
  go mine theirs, List.length theirs

let run_dis_mode iters per =
  code_data_ok := false;
  let lines_ok = ref 0 and failures = ref 0 in
  for it = 1 to iters do
    let src =
      if it mod 2 = 0 then rprog ()
      else header ^ String.concat "\n" (List.init per (fun _ -> rinsn ())) ^ "\n" ^ footer in
    (match gas_assemble src with
     | Error _ -> ()
     | Ok g ->
       match compare_disasm g with
       | None, n -> lines_ok := !lines_ok + n
       | Some (m, t), _ ->
         incr failures;
         let f = Printf.sprintf "%s/dis%d.s" tmpdir it in write_file f src;
         if !failures <= 30 then Printf.printf "DIFF %s\n  anvil:   %s\n  objdump: %s\n%!" f m t);
    if it mod 100 = 0 then Printf.printf "  %d files, %d lines identical, %d failures\n%!" it !lines_ok !failures
  done;
  Printf.printf "dis mode: %d objdump lines reproduced exactly; %d differing files\n%!" !lines_ok !failures;
  !failures = 0

let () =
  let mode = if Array.length Sys.argv > 1 then Sys.argv.(1) else "insn" in
  let n = if Array.length Sys.argv > 2 then int_of_string Sys.argv.(2) else 100 in
  let seed = if Array.length Sys.argv > 3 then int_of_string Sys.argv.(3) else 1 in
  rng := Random.State.make [| seed |];
  let ok = match mode with
    | "insn" -> run_insn_mode n 500
    | "prog" -> run_prog_mode n
    | "dis" -> run_dis_mode n 500
    | _ -> prerr_endline "modes: insn | prog | dis"; false in
  exit (if ok then 0 else 1)
