(* Core data types shared by the assembler, the encoder and the disassembler. *)

exception Error of string
let fail fmt = Printf.ksprintf (fun s -> raise (Error s)) fmt

(* ---------- registers ---------- *)

type reg = {
  num : int;      (* 0..15 *)
  size : int;     (* 1, 2, 4, 8 bytes *)
  high : bool;    (* ah/ch/dh/bh: encoded as 4..7 without REX *)
}

let names64 = [| "rax"; "rcx"; "rdx"; "rbx"; "rsp"; "rbp"; "rsi"; "rdi";
                 "r8"; "r9"; "r10"; "r11"; "r12"; "r13"; "r14"; "r15" |]
let names32 = [| "eax"; "ecx"; "edx"; "ebx"; "esp"; "ebp"; "esi"; "edi";
                 "r8d"; "r9d"; "r10d"; "r11d"; "r12d"; "r13d"; "r14d"; "r15d" |]
let names16 = [| "ax"; "cx"; "dx"; "bx"; "sp"; "bp"; "si"; "di";
                 "r8w"; "r9w"; "r10w"; "r11w"; "r12w"; "r13w"; "r14w"; "r15w" |]
let names8 = [| "al"; "cl"; "dl"; "bl"; "spl"; "bpl"; "sil"; "dil";
                "r8b"; "r9b"; "r10b"; "r11b"; "r12b"; "r13b"; "r14b"; "r15b" |]
let names8h = [| "ah"; "ch"; "dh"; "bh" |]

let reg_name r =
  if r.high then names8h.(r.num - 4)
  else match r.size with
    | 8 -> names64.(r.num) | 4 -> names32.(r.num)
    | 2 -> names16.(r.num) | _ -> names8.(r.num)

let reg_table : (string, reg) Hashtbl.t =
  let t = Hashtbl.create 80 in
  let add arr size = Array.iteri (fun i n -> Hashtbl.replace t n { num = i; size; high = false }) arr in
  add names64 8; add names32 4; add names16 2; add names8 1;
  Array.iteri (fun i n -> Hashtbl.replace t n { num = i + 4; size = 1; high = true }) names8h;
  t

let xmm_of_name s =
  let n = String.length s in
  if n >= 4 && n <= 5 && String.sub s 0 3 = "xmm" then
    match int_of_string_opt (String.sub s 3 (n - 3)) with
    | Some k when k >= 0 && k < 16 -> Some k
    | _ -> None
  else None

(* ---------- expressions ---------- *)

type expr =
  | Num of int64
  | Sym of string
  | Dot                                  (* current location '.' *)
  | Neg of expr
  | Not of expr
  | Bin of char * expr * expr            (* + - * / % < > & | ^ ; '<' is <<, '>' is >> *)

let rec expr_to_string = function
  | Num n -> Int64.to_string n
  | Sym s -> s
  | Dot -> "."
  | Neg e -> "-(" ^ expr_to_string e ^ ")"
  | Not e -> "~(" ^ expr_to_string e ^ ")"
  | Bin (c, a, b) ->
    let op = match c with '<' -> "<<" | '>' -> ">>" | c -> String.make 1 c in
    "(" ^ expr_to_string a ^ op ^ expr_to_string b ^ ")"

(* ---------- operands ---------- *)

type base = Breg of reg | Rip

type mem = {
  base : base option;
  index : (reg * int) option;            (* register, scale 1/2/4/8 *)
  disp : expr;
  msize : int option;                    (* from "qword ptr" etc; 16 = xmmword *)
}

type operand =
  | R of reg
  | X of int                             (* xmm register *)
  | I of expr                            (* immediate (incl. "offset sym") *)
  | M of mem
  | L of expr                            (* branch target / bare symbol *)

(* ---------- statements ---------- *)

type stmt =
  | Label of string
  | Insn of { prefixes : string list; mnem : string; ops : operand list; line : int }
  | Data of int * expr list              (* element size, values *)
  | Ascii of string * bool               (* bytes, zero terminated *)
  | Space of expr * int                  (* count, fill byte *)
  | Align of int * int option * int option  (* byte alignment, fill, max skip *)
  | Section of string * string           (* name, flags *)
  | Global of string
  | Equ of string * expr

(* condition codes in hardware order *)
let cc_names = [| "o"; "no"; "b"; "ae"; "e"; "ne"; "be"; "a";
                  "s"; "ns"; "p"; "np"; "l"; "ge"; "le"; "g" |]
let cc_alias = [ "c", 2; "nae", 2; "nb", 3; "nc", 3; "z", 4; "nz", 5; "na", 6; "nbe", 7;
                 "pe", 10; "po", 11; "nge", 12; "nl", 13; "ng", 14; "nle", 15 ]
let cc_of_string s =
  let r = ref None in
  Array.iteri (fun i n -> if n = s then r := Some i) cc_names;
  match !r with Some _ -> !r | None -> List.assoc_opt s cc_alias

let starts_with p s = String.length s >= String.length p && String.sub s 0 (String.length p) = p
let suffix_from k s = String.sub s k (String.length s - k)

(* tail-recursive map: inputs can have hundreds of thousands of items *)
let lmap f l = List.rev (List.rev_map f l)
