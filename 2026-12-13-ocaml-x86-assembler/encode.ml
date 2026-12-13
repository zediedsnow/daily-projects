(* Instruction encoder: operands -> bytes + fixups, choosing exactly the
   encodings GNU as 2.42 picks (without -O). *)
open Types

type fkind =
  | F8 | F16 | F32 | F32S | F64       (* absolute values *)
  | Pc32                               (* rip-relative displacement *)
  | Branch32                           (* call/jmp rel32: PLT32 if preemptible *)

type fixup = { off : int; kind : fkind; e : expr }

type code = { bytes : Bytes.t; fixups : fixup list }

type encoded =
  | Code of code
  | Jump of int option * expr          (* None = jmp, Some cc = jcc; relaxed later *)

(* The assembler supplies a constant evaluator: Some v when the expression
   is already a known absolute constant at this point in the source. *)
type env = {
  const : expr -> int64 option;
  expand : string -> expr option;      (* .equ / .set definitions *)
}

(* ---------- instruction builder ---------- *)

type disp =
  | NoDisp
  | D8 of int
  | D32c of int64
  | D32s of expr * fkind

type imm = { isize : int; ival : expr; ikind : fkind }

type b = {
  mutable p67 : bool;
  mutable p66 : bool;
  mutable rep : int option;
  mutable lock : bool;
  mutable mand : int option;            (* mandatory SSE prefix *)
  mutable w : bool; mutable rr : bool; mutable rx : bool; mutable rb : bool;
  mutable need_rex : bool;
  mutable no_rex : bool;
  mutable opc : int list;
  mutable modrm : int option;
  mutable sib : int option;
  mutable disp : disp;
  mutable imms : imm list;
}

let new_b () = { p67 = false; p66 = false; rep = None; lock = false; mand = None;
                 w = false; rr = false; rx = false; rb = false; need_rex = false; no_rex = false;
                 opc = []; modrm = None; sib = None; disp = NoDisp; imms = [] }

let note8 b (r : reg) =
  if r.size = 1 then begin
    if r.high then b.no_rex <- true
    else if r.num >= 4 && r.num <= 7 then b.need_rex <- true
  end

let set_size b size =
  match size with
  | 2 -> b.p66 <- true
  | 8 -> b.w <- true
  | _ -> ()

let fits8 v = Int64.compare v (-128L) >= 0 && Int64.compare v 127L <= 0

(* value seen as a signed integer of [size] bytes *)
let sext size v =
  match size with
  | 1 -> Int64.of_int (((Int64.to_int v land 0xff) lxor 0x80) - 0x80)
  | 2 -> Int64.of_int (((Int64.to_int v land 0xffff) lxor 0x8000) - 0x8000)
  | 4 -> Int64.of_int32 (Int64.to_int32 v)
  | _ -> v

let set_reg b regfield_num =
  b.rr <- regfield_num >= 8;
  regfield_num land 7

(* encode the r/m operand; [regf] is the 3-bit reg field (already masked) *)
let set_rm env b regf (op : operand) =
  match op with
  | R r ->
    note8 b r;
    b.rb <- r.num >= 8;
    b.modrm <- Some (0xc0 lor (regf lsl 3) lor (r.num land 7))
  | X k ->
    b.rb <- k >= 8;
    b.modrm <- Some (0xc0 lor (regf lsl 3) lor (k land 7))
  | M m ->
    let dconst = env.const m.disp in
    let asz r = if r.size = 4 then b.p67 <- true else if r.size <> 8 then fail "bad address register" in
    (match m.base with Some (Breg r) -> asz r | _ -> ());
    (match m.index with Some (r, _) -> asz r | None -> ());
    let scale_bits s = match s with 1 -> 0 | 2 -> 1 | 4 -> 2 | _ -> 3 in
    (match m.base, m.index with
     | Some Rip, Some _ -> fail "rip cannot be combined with an index"
     | Some Rip, None ->
       b.modrm <- Some ((regf lsl 3) lor 5);
       b.disp <- (match dconst with
           | Some v -> D32c v
           | None -> D32s (m.disp, Pc32))
     | None, idx ->
       let ib, ix = match idx with
         | None -> 4, false
         | Some (r, _) -> r.num land 7, r.num >= 8 in
       let ss = match idx with Some (_, s) -> scale_bits s | None -> 0 in
       b.rx <- ix;
       b.modrm <- Some ((regf lsl 3) lor 4);
       b.sib <- Some ((ss lsl 6) lor (ib lsl 3) lor 5);
       b.disp <- (match dconst with Some v -> D32c v | None -> D32s (m.disp, F32S))
     | Some (Breg br), idx ->
       b.rb <- br.num >= 8;
       let lo = br.num land 7 in
       let md, d = match dconst with
         | Some 0L when lo <> 5 -> 0, NoDisp
         | Some v when fits8 v -> 1, D8 (Int64.to_int v)
         | Some v -> 2, D32c v
         | None -> 2, D32s (m.disp, F32S) in
       b.disp <- d;
       (match idx with
        | None when lo <> 4 -> b.modrm <- Some ((md lsl 6) lor (regf lsl 3) lor lo)
        | None ->
          b.modrm <- Some ((md lsl 6) lor (regf lsl 3) lor 4);
          b.sib <- Some (0x24)
        | Some (ir, s) ->
          b.rx <- ir.num >= 8;
          b.modrm <- Some ((md lsl 6) lor (regf lsl 3) lor 4);
          b.sib <- Some ((scale_bits s lsl 6) lor ((ir.num land 7) lsl 3) lor lo)))
  | L e -> (* bare symbol used as memory: absolute disp32 *)
    b.modrm <- Some ((regf lsl 3) lor 4);
    b.sib <- Some 0x25;
    b.disp <- (match env.const e with Some v -> D32c v | None -> D32s (e, F32S))
  | I _ -> fail "immediate where memory/register expected"

let put_le buf v n =
  for i = 0 to n - 1 do
    Buffer.add_char buf (Char.chr (Int64.to_int (Int64.logand (Int64.shift_right_logical v (8 * i)) 0xffL)))
  done

let finish env b : code =
  let buf = Buffer.create 16 in
  let fix = ref [] in
  let byte x = Buffer.add_char buf (Char.chr (x land 0xff)) in
  if b.p67 then byte 0x67;
  if b.p66 then byte 0x66;
  (match b.rep with Some r -> byte r | None -> ());
  if b.lock then byte 0xf0;
  (match b.mand with Some m -> byte m | None -> ());
  let rex = (if b.w then 8 else 0) lor (if b.rr then 4 else 0) lor (if b.rx then 2 else 0) lor (if b.rb then 1 else 0) in
  if rex <> 0 || b.need_rex then begin
    if b.no_rex then fail "can't encode a high byte register in an instruction requiring REX";
    byte (0x40 lor rex)
  end;
  List.iter byte b.opc;
  (match b.modrm with Some m -> byte m | None -> ());
  (match b.sib with Some s -> byte s | None -> ());
  (match b.disp with
   | NoDisp -> ()
   | D8 v -> byte v
   | D32c v -> put_le buf v 4
   | D32s (e, k) -> fix := { off = Buffer.length buf; kind = k; e } :: !fix; put_le buf 0L 4);
  List.iter (fun im ->
      match env.const im.ival with
      | Some v -> put_le buf v im.isize
      | None -> fix := { off = Buffer.length buf; kind = im.ikind; e = im.ival } :: !fix; put_le buf 0L im.isize)
    (List.rev b.imms);
  { bytes = Buffer.to_bytes buf; fixups = List.rev !fix }

let add_imm b isize ival ikind = b.imms <- { isize; ival; ikind } :: b.imms

(* ---------- operand helpers ---------- *)

let mem_like = function M _ | L _ -> true | _ -> false

let op_size = function
  | R r -> Some r.size
  | M m -> m.msize
  | L _ -> None
  | X _ -> Some 16
  | I _ -> None

(* size of a two-operand instruction: from a register, else from ptr *)
let size2 a c =
  match a, c with
  | R r, _ -> r.size
  | _, R r -> r.size
  | _ -> (match op_size a with Some s -> s | None ->
      match op_size c with Some s -> s | None -> fail "operand size not specified")

let size1 a = match op_size a with Some s -> s | None -> fail "operand size not specified"

let imm_kind size = match size with 1 -> F8 | 2 -> F16 | 4 -> F32 | _ -> F32S
let imm_bytes size = if size = 8 then 4 else size

(* an operand that may serve as an immediate: I e, or L e that is a known constant *)
let as_imm env = function
  | I e -> Some e
  | L e when env.const e <> None -> Some e
  | _ -> None

(* treat L e that is a constant as an immediate everywhere *)
(* gas decides "memory or immediate" for an unbracketed Intel operand by
   whether it is relocatable: a lone symbol is memory, a difference of
   two symbols (net symbol weight 0) is an absolute immediate. *)
let rec sym_weight env e = match e with
  | Num _ -> 0
  | Sym s -> if env.const e <> None then 0
    else (match env.expand s with Some d -> sym_weight env d | None -> 1)
  | Dot -> 1
  | Neg a -> - (sym_weight env a)
  | Not a -> if sym_weight env a = 0 then 0 else 1
  | Bin ('+', a, b) -> sym_weight env a + sym_weight env b
  | Bin ('-', a, b) -> sym_weight env a - sym_weight env b
  | Bin (_, a, b) -> if sym_weight env a = 0 && sym_weight env b = 0 then 0 else 1

let norm env op = match op with
  | L e when env.const e <> None || sym_weight env e = 0 -> I e
  | op -> op

let is_acc = function R r -> r.num = 0 && not r.high | _ -> false

(* ---------- the encoder ---------- *)

let alu_ops = [ "add", 0; "or", 1; "adc", 2; "sbb", 3; "and", 4; "sub", 5; "xor", 6; "cmp", 7 ]
let shift_ops = [ "rol", 0; "ror", 1; "rcl", 2; "rcr", 3; "shl", 4; "sal", 4; "shr", 5; "sar", 7 ]
let unary_ops = [ "not", 2; "neg", 3; "mul", 4; "div", 6; "idiv", 7 ]
let bt_ops = [ "bt", 0; "bts", 1; "btr", 2; "btc", 3 ]

let plain = [
  "ret", [0xc3]; "leave", [0xc9]; "nop", [0x90]; "hlt", [0xf4]; "int3", [0xcc];
  "syscall", [0x0f; 0x05]; "cpuid", [0x0f; 0xa2]; "rdtsc", [0x0f; 0x31]; "ud2", [0x0f; 0x0b];
  "clc", [0xf8]; "stc", [0xf9]; "cmc", [0xf5]; "cld", [0xfc]; "std", [0xfd];
  "cwde", [0x98]; "cdq", [0x99]; "sahf", [0x9e]; "lahf", [0x9f];
  "pushfq", [0x9c]; "popfq", [0x9d]; "pushf", [0x9c]; "popf", [0x9d];
  "mfence", [0x0f; 0xae; 0xf0]; "lfence", [0x0f; 0xae; 0xe8]; "sfence", [0x0f; 0xae; 0xf8];
  "movsb", [0xa4]; "stosb", [0xaa]; "lodsb", [0xac]; "scasb", [0xae]; "cmpsb", [0xa6];
  "movsd", [0xa5]; "stosd", [0xab]; "lodsd", [0xad]; "scasd", [0xaf]; "cmpsd", [0xa7];
]
let plain66 = [ "cbw", [0x98]; "cwd", [0x99]; "movsw", [0xa5]; "stosw", [0xab]; "lodsw", [0xad];
                "scasw", [0xaf]; "cmpsw", [0xa7] ]
let plainw = [ "cdqe", [0x98]; "cqo", [0x99]; "movsq", [0xa5]; "stosq", [0xab]; "lodsq", [0xad];
               "scasq", [0xaf]; "cmpsq", [0xa7] ]

(* SSE: mnemonic -> mandatory prefix, load opcode, store opcode, memory size *)
let sse = [
  (* scalar double *)
  "movsd", (Some 0xf2, 0x10, Some 0x11, 8); "addsd", (Some 0xf2, 0x58, None, 8);
  "mulsd", (Some 0xf2, 0x59, None, 8); "subsd", (Some 0xf2, 0x5c, None, 8);
  "divsd", (Some 0xf2, 0x5e, None, 8); "sqrtsd", (Some 0xf2, 0x51, None, 8);
  "minsd", (Some 0xf2, 0x5d, None, 8); "maxsd", (Some 0xf2, 0x5f, None, 8);
  "cvtsd2ss", (Some 0xf2, 0x5a, None, 8);
  (* scalar single *)
  "movss", (Some 0xf3, 0x10, Some 0x11, 4); "addss", (Some 0xf3, 0x58, None, 4);
  "mulss", (Some 0xf3, 0x59, None, 4); "subss", (Some 0xf3, 0x5c, None, 4);
  "divss", (Some 0xf3, 0x5e, None, 4); "sqrtss", (Some 0xf3, 0x51, None, 4);
  "minss", (Some 0xf3, 0x5d, None, 4); "maxss", (Some 0xf3, 0x5f, None, 4);
  "cvtss2sd", (Some 0xf3, 0x5a, None, 4);
  (* packed double *)
  "addpd", (Some 0x66, 0x58, None, 16); "mulpd", (Some 0x66, 0x59, None, 16);
  "subpd", (Some 0x66, 0x5c, None, 16); "divpd", (Some 0x66, 0x5e, None, 16);
  "sqrtpd", (Some 0x66, 0x51, None, 16); "minpd", (Some 0x66, 0x5d, None, 16);
  "maxpd", (Some 0x66, 0x5f, None, 16); "andpd", (Some 0x66, 0x54, None, 16);
  "andnpd", (Some 0x66, 0x55, None, 16); "orpd", (Some 0x66, 0x56, None, 16);
  "xorpd", (Some 0x66, 0x57, None, 16); "movapd", (Some 0x66, 0x28, Some 0x29, 16);
  "movupd", (Some 0x66, 0x10, Some 0x11, 16); "unpcklpd", (Some 0x66, 0x14, None, 16);
  "unpckhpd", (Some 0x66, 0x15, None, 16);
  (* packed single *)
  "addps", (None, 0x58, None, 16); "mulps", (None, 0x59, None, 16);
  "subps", (None, 0x5c, None, 16); "divps", (None, 0x5e, None, 16);
  "sqrtps", (None, 0x51, None, 16); "minps", (None, 0x5d, None, 16);
  "maxps", (None, 0x5f, None, 16); "andps", (None, 0x54, None, 16);
  "andnps", (None, 0x55, None, 16); "orps", (None, 0x56, None, 16);
  "xorps", (None, 0x57, None, 16); "movaps", (None, 0x28, Some 0x29, 16);
  "movups", (None, 0x10, Some 0x11, 16); "unpcklps", (None, 0x14, None, 16);
  (* compares *)
  "ucomisd", (Some 0x66, 0x2e, None, 8); "comisd", (Some 0x66, 0x2f, None, 8);
  "ucomiss", (None, 0x2e, None, 4); "comiss", (None, 0x2f, None, 4);
  (* integer SSE2 *)
  "pxor", (Some 0x66, 0xef, None, 16); "pand", (Some 0x66, 0xdb, None, 16);
  "por", (Some 0x66, 0xeb, None, 16); "paddd", (Some 0x66, 0xfe, None, 16);
  "paddq", (Some 0x66, 0xd4, None, 16); "psubd", (Some 0x66, 0xfa, None, 16);
  "psubq", (Some 0x66, 0xfb, None, 16); "pmuludq", (Some 0x66, 0xf4, None, 16);
  "pcmpeqd", (Some 0x66, 0x76, None, 16); "punpcklqdq", (Some 0x66, 0x6c, None, 16);
  "movdqa", (Some 0x66, 0x6f, Some 0x7f, 16); "movdqu", (Some 0xf3, 0x6f, Some 0x7f, 16);
]

let check_mem_size m want =
  match m with
  | M { msize = Some s; _ } when s <> want -> fail "operand size mismatch"
  | _ -> ()

let lockable = [ "add"; "adc"; "and"; "btc"; "btr"; "bts"; "cmpxchg"; "dec"; "inc"; "neg"; "not";
                 "or"; "sbb"; "sub"; "xadd"; "xchg"; "xor" ]

let encode (env : env) (prefixes : string list) (mnem : string) (ops : operand list) : encoded =
  let ops = List.map (norm env) ops in
  if List.mem "lock" prefixes then begin
    match ops with
    | (M _ | L _) :: _ when List.mem mnem lockable -> ()
    | _ -> fail "expecting lockable instruction after `lock'"
  end;
  let b = new_b () in
  List.iter (function
      | "rep" | "repe" | "repz" -> b.rep <- Some 0xf3
      | "repne" | "repnz" -> b.rep <- Some 0xf2
      | "lock" -> b.lock <- true
      | p -> fail "unknown prefix %s" p) prefixes;
  let done_ () = Code (finish env b) in
  let rm_reg opc8 opc size ~rm ~reg =
    (* "MR"/"RM" forms: reg goes into the reg field *)
    set_size b size;
    (match reg with R r -> note8 b r | _ -> ());
    let regnum = match reg with R r -> r.num | X k -> k | _ -> fail "register expected" in
    let f = set_reg b regnum in
    set_rm env b f rm;
    b.opc <- (if size = 1 then opc8 else opc);
    done_ () in
  let rm_ext opc8 opc size ext rm =
    set_size b size;
    set_rm env b ext rm;
    b.opc <- (if size = 1 then opc8 else opc) in
  let cc_suffix pfx =
    if starts_with pfx mnem then cc_of_string (suffix_from (String.length pfx) mnem) else None in
  match mnem, ops with
  (* ----- ALU ----- *)
  | m, [ dst; src ] when List.mem_assoc m alu_ops ->
    let k = List.assoc m alu_ops in
    (match dst, src with
     | (R _ | M _ | L _), R _ -> rm_reg [8*k] [8*k+1] (size2 dst src) ~rm:dst ~reg:src
     | R _, (M _ | L _) -> rm_reg [8*k+2] [8*k+3] (size2 dst src) ~rm:src ~reg:dst
     | (R _ | M _ | L _), I e ->
       let size = size1 dst in
       (match dst with R r -> note8 b r | _ -> ());
       let cv = env.const e in
       if size = 1 then begin
         if is_acc dst then (b.opc <- [8*k+4]; add_imm b 1 e F8)
         else (rm_ext [0x80] [0x80] 1 k dst; add_imm b 1 e F8)
       end else begin
         set_size b size;
         match cv with
         | Some v when fits8 (sext size v) -> set_rm env b k dst; b.opc <- [0x83]; add_imm b 1 e F8
         | _ when is_acc dst -> b.opc <- [8*k+5]; add_imm b (imm_bytes size) e (imm_kind size)
         | _ -> set_rm env b k dst; b.opc <- [0x81]; add_imm b (imm_bytes size) e (imm_kind size)
       end;
       done_ ()
     | _ -> fail "bad operands for %s" m)
  (* ----- MOV ----- *)
  | "mov", [ dst; src ] ->
    (match dst, src with
     | (R _ | M _ | L _), R _ -> rm_reg [0x88] [0x89] (size2 dst src) ~rm:dst ~reg:src
     | R _, (M _ | L _) -> rm_reg [0x8a] [0x8b] (size2 dst src) ~rm:src ~reg:dst
     | R r, I e ->
       note8 b r;
       b.rb <- r.num >= 8;
       (match r.size with
        | 1 -> b.opc <- [0xb0 + (r.num land 7)]; add_imm b 1 e F8
        | 2 -> b.p66 <- true; b.opc <- [0xb8 + (r.num land 7)]; add_imm b 2 e F16
        | 4 -> b.opc <- [0xb8 + (r.num land 7)]; add_imm b 4 e F32
        | _ ->
          b.w <- true;
          (match env.const e with
           | Some v when Int64.compare v (-2147483648L) >= 0 && Int64.compare v 2147483647L <= 0 ->
             b.rb <- false; set_rm env b 0 dst; b.opc <- [0xc7]; add_imm b 4 e F32S
           | Some _ -> b.opc <- [0xb8 + (r.num land 7)]; add_imm b 8 e F64
           | None -> b.rb <- false; set_rm env b 0 dst; b.opc <- [0xc7]; add_imm b 4 e F32S));
       done_ ()
     | (M _ | L _), I e ->
       let size = size1 dst in
       rm_ext [0xc6] [0xc7] size 0 dst; add_imm b (imm_bytes size) e (imm_kind size); done_ ()
     | _ -> fail "bad operands for mov")
  | "movabs", [ R r; I e ] when r.size = 8 ->
    b.w <- true; b.rb <- r.num >= 8; b.opc <- [0xb8 + (r.num land 7)]; add_imm b 8 e F64; done_ ()
  (* ----- TEST ----- *)
  | "test", [ dst; src ] ->
    (match dst, src with
     | (R _ | M _ | L _), R _ -> rm_reg [0x84] [0x85] (size2 dst src) ~rm:dst ~reg:src
     | R _, (M _ | L _) -> rm_reg [0x84] [0x85] (size2 dst src) ~rm:src ~reg:dst
     | (R _ | M _ | L _), I e ->
       let size = size1 dst in
       (match dst with R r -> note8 b r | _ -> ());
       if is_acc dst then begin
         set_size b size; b.opc <- [if size = 1 then 0xa8 else 0xa9]
       end else rm_ext [0xf6] [0xf7] size 0 dst;
       add_imm b (imm_bytes size) e (imm_kind size); done_ ()
     | _ -> fail "bad operands for test")
  (* ----- XCHG ----- *)
  | "xchg", [ R a; R c ] when a.size >= 2 && (is_acc (R a) || is_acc (R c)) ->
    let other = if is_acc (R a) then c else a in
    if is_acc (R a) && is_acc (R c) then begin
      match a.size with
      | 4 -> b.opc <- [0x87]; b.modrm <- Some 0xc0; done_ ()
      | 2 -> b.p66 <- true; b.opc <- [0x90]; done_ ()
      | _ -> b.opc <- [0x90]; done_ ()
    end else begin
      set_size b a.size; b.rb <- other.num >= 8; b.opc <- [0x90 + (other.num land 7)]; done_ ()
    end
  | "xchg", [ (R _ as x); (R _ as y) ] -> rm_reg [0x86] [0x87] (size2 x y) ~rm:x ~reg:y
  | "xchg", [ (M _ | L _) as m; (R _ as r) ] | "xchg", [ (R _ as r); ((M _ | L _) as m) ] ->
    rm_reg [0x86] [0x87] (size2 m r) ~rm:m ~reg:r
  (* ----- unary ----- *)
  | ("inc" | "dec"), [ x ] -> rm_ext [0xfe] [0xff] (size1 x) (if mnem = "inc" then 0 else 1) x;
    (match x with R r -> note8 b r | _ -> ()); done_ ()
  | m, [ x ] when List.mem_assoc m unary_ops ->
    rm_ext [0xf6] [0xf7] (size1 x) (List.assoc m unary_ops) x; done_ ()
  | "imul", [ x ] -> rm_ext [0xf6] [0xf7] (size1 x) 5 x; done_ ()
  | "imul", [ (R d) as dst; ((R _ | M _ | L _) as src) ] ->
    set_size b d.size; let f = set_reg b d.num in set_rm env b f src; b.opc <- [0x0f; 0xaf]; done_ ()
  | "imul", ([ (R d) as dst; ((R _ | M _ | L _) as src); I e ] | [ (R d as dst) as src; I e ]) ->
    ignore dst;
    set_size b d.size; let f = set_reg b d.num in set_rm env b f src;
    (match env.const e with
     | Some v when fits8 (sext d.size v) -> b.opc <- [0x6b]; add_imm b 1 e F8
     | _ -> b.opc <- [0x69]; add_imm b (imm_bytes d.size) e (imm_kind d.size));
    done_ ()
  (* ----- shifts ----- *)
  | m, [ x; cnt ] when List.mem_assoc m shift_ops ->
    let k = List.assoc m shift_ops in
    let size = size1 x in
    (match cnt with
     | R { num = 1; size = 1; high = false } -> rm_ext [0xd2] [0xd3] size k x
     | I e ->
       (match env.const e with
        | Some 1L -> rm_ext [0xd0] [0xd1] size k x
        | _ -> rm_ext [0xc0] [0xc1] size k x; add_imm b 1 e F8)
     | _ -> fail "bad shift count");
    done_ ()
  | ("shld" | "shrd"), [ x; (R r); cnt ] ->
    let base = if mnem = "shld" then 0xa4 else 0xac in
    set_size b r.size; let f = set_reg b r.num in set_rm env b f x;
    (match cnt with
     | I e -> b.opc <- [0x0f; base]; add_imm b 1 e F8
     | R { num = 1; size = 1; high = false } -> b.opc <- [0x0f; base + 1]
     | _ -> fail "bad shift count");
    done_ ()
  (* ----- stack ----- *)
  | "push", [ R r ] when r.size = 8 || r.size = 2 ->
    if r.size = 2 then b.p66 <- true; b.rb <- r.num >= 8; b.opc <- [0x50 + (r.num land 7)]; done_ ()
  | "pop", [ R r ] when r.size = 8 || r.size = 2 ->
    if r.size = 2 then b.p66 <- true; b.rb <- r.num >= 8; b.opc <- [0x58 + (r.num land 7)]; done_ ()
  | "push", [ I e ] ->
    (match env.const e with
     | Some v when fits8 v -> b.opc <- [0x6a]; add_imm b 1 e F8
     | _ -> b.opc <- [0x68]; add_imm b 4 e F32S);
    done_ ()
  | "push", [ (M _ | L _) as x ] ->
    if op_size x = Some 2 then b.p66 <- true; set_rm env b 6 x; b.opc <- [0xff]; done_ ()
  | "pop", [ (M _ | L _) as x ] ->
    if op_size x = Some 2 then b.p66 <- true; set_rm env b 0 x; b.opc <- [0x8f]; done_ ()
  (* ----- addressing / extension ----- *)
  | "lea", [ R d; ((M _ | L _) as src) ] ->
    set_size b d.size; let f = set_reg b d.num in set_rm env b f src; b.opc <- [0x8d];
    (* a 16/32-bit lea truncates the address: gas uses R_X86_64_32 *)
    (match b.disp with D32s (e, F32S) when d.size < 8 -> b.disp <- D32s (e, F32) | _ -> ());
    done_ ()
  | ("movzx" | "movsx"), [ R d; src ] ->
    let ss = size1 src in
    let base = if mnem = "movzx" then 0xb6 else 0xbe in
    set_size b d.size; let f = set_reg b d.num in set_rm env b f src;
    (match src with R r -> note8 b r | _ -> ());
    b.opc <- [0x0f; (if ss = 1 then base else base + 1)]; done_ ()
  | "movsxd", [ R d; src ] ->
    set_size b d.size; let f = set_reg b d.num in set_rm env b f src; b.opc <- [0x63]; done_ ()
  (* ----- branches ----- *)
  | "jmp", [ L e ] -> Jump (None, e)
  | m, [ L e ] when m.[0] = 'j' && cc_suffix "j" <> None ->
    (match cc_suffix "j" with Some c -> Jump (Some c, e) | None -> assert false)
  | "call", [ L e ] ->
    let buf = Bytes.make 5 '\000' in Bytes.set buf 0 '\xe8';
    Code { bytes = buf; fixups = [ { off = 1; kind = Branch32; e } ] }
  | ("jmp" | "call"), [ ((R _ | M _) as x) ] ->
    (match x with R r when r.size <> 8 -> fail "%s needs a 64-bit register" mnem | _ -> ());
    set_rm env b (if mnem = "jmp" then 4 else 2) x; b.opc <- [0xff]; done_ ()
  | "ret", [ I e ] -> b.opc <- [0xc2]; add_imm b 2 e F16; done_ ()
  | "int", [ I e ] when env.const e = Some 3L -> b.opc <- [0xcc]; done_ ()
  | "int", [ I e ] -> b.opc <- [0xcd]; add_imm b 1 e F8; done_ ()
  (* ----- condition codes ----- *)
  | m, [ x ] when starts_with "set" m && cc_suffix "set" <> None ->
    (match cc_suffix "set" with
     | Some c -> set_rm env b 0 x; (match x with R r -> note8 b r | _ -> ()); b.opc <- [0x0f; 0x90 + c]; done_ ()
     | None -> assert false)
  | m, [ R d; src ] when starts_with "cmov" m && cc_suffix "cmov" <> None ->
    (match cc_suffix "cmov" with
     | Some c -> set_size b d.size; let f = set_reg b d.num in set_rm env b f src;
       b.opc <- [0x0f; 0x40 + c]; done_ ()
     | None -> assert false)
  (* ----- bit ops ----- *)
  | m, [ x; R r ] when List.mem_assoc m bt_ops ->
    let k = List.assoc m bt_ops in
    rm_reg [] [0x0f; 0xa3 + 8 * k] (size2 x (R r)) ~rm:x ~reg:(R r)
  | m, [ x; I e ] when List.mem_assoc m bt_ops ->
    rm_ext [] [0x0f; 0xba] (size1 x) (4 + List.assoc m bt_ops) x; add_imm b 1 e F8; done_ ()
  | ("bsf" | "bsr"), [ R d; src ] ->
    set_size b d.size; let f = set_reg b d.num in set_rm env b f src;
    b.opc <- [0x0f; if mnem = "bsf" then 0xbc else 0xbd]; done_ ()
  | ("popcnt" | "tzcnt" | "lzcnt"), [ R d; src ] ->
    b.mand <- Some 0xf3;
    set_size b d.size; let f = set_reg b d.num in set_rm env b f src;
    b.opc <- [0x0f; (match mnem with "popcnt" -> 0xb8 | "tzcnt" -> 0xbc | _ -> 0xbd)]; done_ ()
  | "bswap", [ R r ] when r.size >= 4 ->
    set_size b r.size; b.rb <- r.num >= 8; b.opc <- [0x0f; 0xc8 + (r.num land 7)]; done_ ()
  | ("xadd" | "cmpxchg"), [ x; R r ] ->
    let o = if mnem = "xadd" then 0xc0 else 0xb0 in
    rm_reg [0x0f; o] [0x0f; o + 1] (size2 x (R r)) ~rm:x ~reg:(R r)
  | "nop", [ x ] -> rm_ext [] [0x0f; 0x1f] (size1 x) 0 x; done_ ()
  (* ----- SSE conversions & moves between register files ----- *)
  | ("cvtsi2sd" | "cvtsi2ss"), [ X d; src ] ->
    b.mand <- Some (if mnem = "cvtsi2sd" then 0xf2 else 0xf3);
    let s = size1 src in
    if s = 8 then b.w <- true else if s <> 4 then fail "bad source size";
    let f = set_reg b d in set_rm env b f src; b.opc <- [0x0f; 0x2a]; done_ ()
  | ("cvttsd2si" | "cvtsd2si" | "cvttss2si" | "cvtss2si"), [ R d; src ] ->
    let sd = mnem.[String.length mnem - 4] = 'd' in
    b.mand <- Some (if sd then 0xf2 else 0xf3);
    check_mem_size src (if sd then 8 else 4);
    if d.size = 8 then b.w <- true;
    let f = set_reg b d.num in set_rm env b f src;
    b.opc <- [0x0f; if starts_with "cvtt" mnem then 0x2c else 0x2d]; done_ ()
  | "movq", [ X d; R r ] -> b.mand <- Some 0x66; b.w <- true; let f = set_reg b d in set_rm env b f (R r); b.opc <- [0x0f; 0x6e]; done_ ()
  | "movq", [ R r; X s ] -> b.mand <- Some 0x66; b.w <- true; let f = set_reg b s in set_rm env b f (R r); b.opc <- [0x0f; 0x7e]; done_ ()
  | "movq", [ X d; ((X _ | M _ | L _) as src) ] ->
    b.mand <- Some 0xf3; let f = set_reg b d in set_rm env b f src; b.opc <- [0x0f; 0x7e]; done_ ()
  | "movq", [ ((M _ | L _) as dst); X s ] ->
    b.mand <- Some 0x66; let f = set_reg b s in set_rm env b f dst; b.opc <- [0x0f; 0xd6]; done_ ()
  | "movd", [ X d; src ] -> b.mand <- Some 0x66; let f = set_reg b d in set_rm env b f src; b.opc <- [0x0f; 0x6e]; done_ ()
  | "movd", [ dst; X s ] -> b.mand <- Some 0x66; let f = set_reg b s in set_rm env b f dst; b.opc <- [0x0f; 0x7e]; done_ ()
  | "pshufd", [ X d; src; I e ] ->
    b.mand <- Some 0x66; let f = set_reg b d in set_rm env b f src; b.opc <- [0x0f; 0x70]; add_imm b 1 e F8; done_ ()
  | ("shufpd" | "shufps"), [ X d; src; I e ] ->
    if mnem = "shufpd" then b.mand <- Some 0x66;
    let f = set_reg b d in set_rm env b f src; b.opc <- [0x0f; 0xc6]; add_imm b 1 e F8; done_ ()
  | m, [ X d; ((X _ | M _ | L _) as src) ] when List.mem_assoc m sse ->
    let mp, op, _, _ = List.assoc m sse in
    b.mand <- mp; let f = set_reg b d in set_rm env b f src; b.opc <- [0x0f; op]; done_ ()
  | m, [ ((M _ | L _) as dst); X s ] when List.mem_assoc m sse ->
    (match List.assoc m sse with
     | mp, _, Some st, _ -> b.mand <- mp; let f = set_reg b s in set_rm env b f dst; b.opc <- [0x0f; st]; done_ ()
     | _ -> fail "%s has no store form" m)
  (* ----- no operands ----- *)
  | "pause", [] -> b.rep <- Some 0xf3; b.opc <- [0x90]; done_ ()
  | m, [] when List.mem_assoc m plain -> b.opc <- List.assoc m plain; done_ ()
  | m, [] when List.mem_assoc m plain66 -> b.p66 <- true; b.opc <- List.assoc m plain66; done_ ()
  | m, [] when List.mem_assoc m plainw -> b.w <- true; b.opc <- List.assoc m plainw; done_ ()
  | m, _ -> fail "unsupported instruction or operands: %s" m
