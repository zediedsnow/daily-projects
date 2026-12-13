(* Parser for GNU-as flavoured Intel syntax (".intel_syntax noprefix"). *)
open Types

(* ---------- tokens ---------- *)

type tok =
  | Id of string
  | N of int64
  | Str of string
  | P of string            (* punctuation / operator *)
  | Fl of float            (* floating literal, only valid in .double/.float *)

let is_id_start c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c = '_' || c = '.' || c = '$'
let is_id_char c = is_id_start c || (c >= '0' && c <= '9')

let parse_number s =
  let n = String.length s in
  let s' = String.lowercase_ascii s in
  try
    if n > 2 && (String.sub s' 0 2 = "0x") then Int64.of_string s'
    else if n > 2 && String.sub s' 0 2 = "0b" then Int64.of_string s'
    else if n > 1 && s.[0] = '0' then Int64.of_string ("0o" ^ String.sub s 1 (n - 1))
    else if s' <> "" && s'.[n-1] = 'h' then Int64.of_string ("0x" ^ String.sub s' 0 (n - 1))
    else Int64.of_string s
  with _ -> fail "bad number '%s'" s

let unescape_char s i =
  (* returns (char code, next index) for an escape starting after the backslash *)
  let c = s.[i] in
  match c with
  | 'n' -> 10, i + 1 | 't' -> 9, i + 1 | 'r' -> 13, i + 1 | '0' .. '7' ->
    let j = ref i and v = ref 0 in
    while !j < String.length s && !j < i + 3 && s.[!j] >= '0' && s.[!j] <= '7' do
      v := !v * 8 + Char.code s.[!j] - 48; incr j done;
    (!v land 255), !j
  | 'x' ->
    let j = ref (i + 1) and v = ref 0 in
    let hex c = match c with '0'..'9' -> Some (Char.code c - 48)
                           | 'a'..'f' -> Some (Char.code c - 87) | 'A'..'F' -> Some (Char.code c - 55) | _ -> None in
    while !j < String.length s && hex s.[!j] <> None do
      (match hex s.[!j] with Some h -> v := !v * 16 + h | None -> ()); incr j done;
    (!v land 255), !j
  | 'b' -> 8, i + 1 | 'f' -> 12, i + 1 | 'v' -> 11, i + 1 | 'a' -> 7, i + 1
  | c -> Char.code c, i + 1

let tokenize s =
  let n = String.length s in
  let toks = ref [] in
  let i = ref 0 in
  while !i < n do
    let c = s.[!i] in
    if c = ' ' || c = '\t' || c = '\r' then incr i
    else if is_id_start c then begin
      let j = ref !i in
      while !j < n && is_id_char s.[!j] do incr j done;
      toks := Id (String.sub s !i (!j - !i)) :: !toks; i := !j
    end else if c >= '0' && c <= '9' then begin
      let j = ref !i in
      while !j < n && (is_id_char s.[!j]
                       || ((s.[!j] = '-' || s.[!j] = '+') && !j > !i
                           && (s.[!j-1] = 'e' || s.[!j-1] = 'E')
                           && not (!j - !i > 1 && (s.[!i+1] = 'x' || s.[!i+1] = 'X')))) do incr j done;
      let w = String.sub s !i (!j - !i) in
      let hexlike = String.length w > 1 && (w.[1] = 'x' || w.[1] = 'X' || w.[1] = 'b' || w.[1] = 'B') in
      let floaty = String.contains w '.' || String.contains w 'e' || String.contains w 'E' in
      if floaty && not hexlike && (String.contains w '.' || float_of_string_opt w <> None) then begin
        (match float_of_string_opt w with
         | Some f -> toks := Fl f :: !toks
         | None -> fail "bad number '%s'" w);
        i := !j
      end else begin
      (* local numeric labels like 1f / 1b *)
      let lw = String.length w in
      if lw >= 2 && (w.[lw-1] = 'f' || w.[lw-1] = 'b') && String.for_all (fun c -> c >= '0' && c <= '9') (String.sub w 0 (lw-1))
      then toks := Id w :: !toks
      else toks := N (parse_number w) :: !toks;
      i := !j
      end
    end else if c = '"' then begin
      let b = Buffer.create 16 in
      let j = ref (!i + 1) in
      while !j < n && s.[!j] <> '"' do
        if s.[!j] = '\\' && !j + 1 < n then begin
          let v, k = unescape_char s (!j + 1) in Buffer.add_char b (Char.chr v); j := k
        end else (Buffer.add_char b s.[!j]; incr j)
      done;
      if !j >= n then fail "unterminated string";
      toks := Str (Buffer.contents b) :: !toks; i := !j + 1
    end else if c = '\'' then begin
      if !i + 1 >= n then fail "bad character literal";
      let v, k =
        if s.[!i + 1] = '\\' then unescape_char s (!i + 2) else Char.code s.[!i + 1], !i + 2 in
      toks := N (Int64.of_int v) :: !toks;
      i := if k < n && s.[k] = '\'' then k + 1 else k
    end else begin
      let two = if !i + 1 < n then String.sub s !i 2 else "" in
      if two = "<<" || two = ">>" then (toks := P two :: !toks; i := !i + 2)
      else (toks := P (String.make 1 c) :: !toks; incr i)
    end
  done;
  List.rev !toks

(* ---------- expressions (gas precedence) ---------- *)

let rec parse_expr toks = parse_add toks
and parse_add toks =
  let l, rest = parse_or toks in
  let rec loop l = function
    | P ("+" | "-" as o) :: rest -> let r, rest = parse_or rest in loop (Bin (o.[0], l, r)) rest
    | rest -> l, rest in
  loop l rest
and parse_or toks =
  let l, rest = parse_mul toks in
  let rec loop l = function
    | P ("|" | "&" | "^" as o) :: rest -> let r, rest = parse_mul rest in loop (Bin (o.[0], l, r)) rest
    | rest -> l, rest in
  loop l rest
and parse_mul toks =
  let l, rest = parse_unary toks in
  let rec loop l = function
    | P ("*" | "/" | "%" as o) :: rest -> let r, rest = parse_unary rest in loop (Bin (o.[0], l, r)) rest
    | P "<<" :: rest -> let r, rest = parse_unary rest in loop (Bin ('<', l, r)) rest
    | P ">>" :: rest -> let r, rest = parse_unary rest in loop (Bin ('>', l, r)) rest
    | rest -> l, rest in
  loop l rest
and parse_unary = function
  | P "-" :: rest -> let e, rest = parse_unary rest in
    (match e with Num n -> Num (Int64.neg n), rest | _ -> Neg e, rest)
  | P "+" :: rest -> parse_unary rest
  | P "~" :: rest -> let e, rest = parse_unary rest in Not e, rest
  | P "(" :: rest ->
    let e, rest = parse_expr rest in
    (match rest with P ")" :: rest -> e, rest | _ -> fail "expected ')'")
  | N n :: rest -> Num n, rest
  | Id "." :: rest -> Dot, rest
  | Id s :: rest -> Sym s, rest
  | _ -> fail "expected expression"

let expr_of_toks toks =
  match parse_expr toks with
  | e, [] -> e
  | _, _ -> fail "junk after expression"

(* ---------- operands ---------- *)

let size_kw = function
  | "byte" -> Some 1 | "word" -> Some 2 | "dword" -> Some 4 | "qword" -> Some 8
  | "xmmword" | "oword" -> Some 16 | _ -> None

(* split a token list at top-level occurrences of a punctuation *)
let split_top sep toks =
  let rec go depth cur acc = function
    | [] -> List.rev (List.rev cur :: acc)
    | (P ("(" | "[") as t) :: r -> go (depth + 1) (t :: cur) acc r
    | (P (")" | "]") as t) :: r -> go (depth - 1) (t :: cur) acc r
    | P s :: r when s = sep && depth = 0 -> go depth [] (List.rev cur :: acc) r
    | t :: r -> go depth (t :: cur) acc r in
  match toks with [] -> [] | _ -> go 0 [] [] toks

let lc = String.lowercase_ascii

let is_reg_tok = function Id s -> Hashtbl.mem reg_table (lc s) || lc s = "rip" | _ -> false

(* parse the inside of [...] into a mem record *)
let parse_mem_inner toks msize extra_disp =
  (* split into signed terms at top level + and - *)
  let terms = ref [] in
  let rec go depth sign cur = function
    | [] -> terms := (sign, List.rev cur) :: !terms
    | (P "(" as t) :: r -> go (depth + 1) sign (t :: cur) r
    | (P ")" as t) :: r -> go (depth - 1) sign (t :: cur) r
    | P ("+" | "-" as o) :: r when depth = 0 && cur <> [] ->
      terms := (sign, List.rev cur) :: !terms; go depth (if o = "+" then 1 else -1) [] r
    | t :: r -> go depth sign (t :: cur) r in
  (match toks with P "-" :: r -> go 0 (-1) [] r | _ -> go 0 1 [] toks);
  let terms = List.rev !terms in
  let base = ref None and index = ref None and disp = ref extra_disp in
  let add_disp sign e =
    let e = if sign < 0 then Neg e else e in
    disp := (match !disp with Num 0L -> e | d -> Bin ('+', d, e)) in
  let add_reg r scale =
    if scale = 0 then begin
      match !base with
      | None -> base := Some r
      | Some _ -> (match r with Breg rr when !index = None -> index := Some (rr, 1)
                               | _ -> fail "bad memory operand")
    end else match r with
      | Breg rr when !index = None -> index := Some (rr, scale)
      | _ -> fail "bad index register" in
  let regof s = if lc s = "rip" then Rip else Breg (Hashtbl.find reg_table (lc s)) in
  List.iter (fun (sign, t) ->
      match t with
      | [ Id s ] when is_reg_tok (Id s) -> if sign < 0 then fail "negative register"; add_reg (regof s) 0
      | [ Id s; P "*"; N k ] when is_reg_tok (Id s) -> add_reg (regof s) (Int64.to_int k)
      | [ N k; P "*"; Id s ] when is_reg_tok (Id s) -> add_reg (regof s) (Int64.to_int k)
      | t -> add_disp sign (expr_of_toks t)) terms;
  (match !index with
   | Some (r, s) when not (List.mem s [1; 2; 4; 8]) -> ignore r; fail "bad scale %d" s
   | Some (r, _) when r.num = 4 && r.size = 8 -> fail "rsp cannot be an index"
   | _ -> ());
  (* simplify constant displacement *)
  let rec cfold e = match e with
    | Num _ | Sym _ | Dot -> e
    | Neg a -> (match cfold a with Num n -> Num (Int64.neg n) | a -> Neg a)
    | Not a -> (match cfold a with Num n -> Num (Int64.lognot n) | a -> Not a)
    | Bin (c, a, b) ->
      (match c, cfold a, cfold b with
       | '+', Num x, Num y -> Num (Int64.add x y)
       | '-', Num x, Num y -> Num (Int64.sub x y)
       | '*', Num x, Num y -> Num (Int64.mul x y)
       | _, a, b -> Bin (c, a, b)) in
  M { base = !base; index = !index; disp = cfold !disp; msize }

let parse_operand toks =
  let toks, msize = match toks with
    | Id k :: Id p :: rest when size_kw (lc k) <> None && lc p = "ptr" -> rest, size_kw (lc k)
    | _ -> toks, None in
  (* drop a segment override like ds: (only accepted, not encoded) *)
  let toks = match toks with
    | Id s :: P ":" :: rest when List.mem (lc s) ["ds"; "es"; "ss"; "cs"] -> rest | _ -> toks in
  match toks with
  | [ Id s ] when Hashtbl.mem reg_table (lc s) && msize = None -> R (Hashtbl.find reg_table (lc s))
  | [ Id s ] when xmm_of_name (lc s) <> None && msize = None ->
    (match xmm_of_name (lc s) with Some k -> X k | None -> assert false)
  | Id o :: rest when lc o = "offset" -> I (expr_of_toks rest)
  | P "[" :: _ ->
    (* [inner] possibly followed by +disp *)
    let rec find_close depth acc = function
      | P "]" :: r when depth = 0 -> List.rev acc, r
      | (P "[" as t) :: r -> find_close (depth + 1) (t :: acc) r
      | (P "]" as t) :: r -> find_close (depth - 1) (t :: acc) r
      | t :: r -> find_close depth (t :: acc) r
      | [] -> fail "missing ']'" in
    let inner, after = find_close 0 [] (List.tl toks) in
    let extra = match after with [] -> Num 0L | P "+" :: r -> expr_of_toks r
                                 | P "-" :: r -> Neg (expr_of_toks r) | _ -> fail "junk after ']'" in
    parse_mem_inner inner msize extra
  | _ ->
    (* expr[...] form, e.g. table[rbx*8] *)
    let rec split_br acc = function
      | P "[" :: r -> Some (List.rev acc, r)
      | t :: r -> split_br (t :: acc) r
      | [] -> None in
    (match split_br [] toks with
     | Some (pre, rest) when pre <> [] ->
       let inner = match List.rev rest with P "]" :: r -> List.rev r | _ -> fail "missing ']'" in
       parse_mem_inner inner msize (expr_of_toks pre)
     | _ ->
       let e = expr_of_toks toks in
       let rec has_sym = function
         | Num _ -> false | Sym _ | Dot -> true
         | Neg a | Not a -> has_sym a | Bin (_, a, b) -> has_sym a || has_sym b in
       if msize <> None then M { base = None; index = None; disp = e; msize }
       else if has_sym e then L e else I e)

(* ---------- lines ---------- *)

let strip_comment s =
  (* '#' starts a comment unless inside a string or char literal *)
  let n = String.length s in
  let b = Buffer.create n in
  let rec go i instr =
    if i >= n then ()
    else let c = s.[i] in
      if instr then begin
        Buffer.add_char b c;
        if c = '\\' && i + 1 < n then (Buffer.add_char b s.[i+1]; go (i + 2) true)
        else go (i + 1) (c <> '"')
      end else if c = '#' then ()
      else if c = '/' && i + 1 < n && s.[i+1] = '/' then ()
      else if c = '\'' && i + 1 < n then begin
        (* character literal: copy up to two/three chars verbatim *)
        Buffer.add_char b c;
        if s.[i+1] = '\\' && i + 2 < n then (Buffer.add_char b s.[i+1]; Buffer.add_char b s.[i+2]; go (i + 3) false)
        else (Buffer.add_char b s.[i+1]; go (i + 2) false)
      end else (Buffer.add_char b c; go (i + 1) (c = '"')) in
  go 0 false; Buffer.contents b

(* split on ';' outside strings *)
let split_statements s =
  let parts = ref [] and b = Buffer.create 64 in
  let instr = ref false in
  String.iteri (fun i c ->
      if !instr then (Buffer.add_char b c; if c = '"' && (i = 0 || s.[i-1] <> '\\') then instr := false)
      else if c = '"' then (Buffer.add_char b c; instr := true)
      else if c = ';' then (parts := Buffer.contents b :: !parts; Buffer.clear b)
      else Buffer.add_char b c) s;
  List.rev (Buffer.contents b :: !parts)

let data_dirs = [ ".byte", 1; ".short", 2; ".word", 2; ".hword", 2; ".value", 2; ".2byte", 2;
                  ".long", 4; ".int", 4; ".4byte", 4; ".quad", 8; ".8byte", 8 ]
let ignored_dirs = [ ".type"; ".size"; ".file"; ".ident"; ".loc"; ".cfi_startproc"; ".cfi_endproc";
                     ".intel_syntax"; ".code64"; ".local"; ".hidden"; ".p2alignl" ]
let prefixes = [ "rep"; "repe"; "repz"; "repne"; "repnz"; "lock" ]

let is_pow2 n = n > 0 && n land (n - 1) = 0
let log2 n = let r = ref 0 in while 1 lsl !r < n do incr r done; !r

let const_int e = match e with Num n -> Int64.to_int n | _ -> fail "expected constant"

let parse_stmt lineno s : stmt list =
  let s = String.trim s in
  if s = "" then [] else
  let toks = tokenize s in
  let rec go toks acc =
    match toks with
    | [] -> List.rev acc
    | Id l :: P ":" :: rest -> go rest (Label l :: acc)
    | N n :: P ":" :: rest -> go rest (Label (Int64.to_string n) :: acc)
    | Id name :: P "=" :: rest -> List.rev (Equ (name, expr_of_toks rest) :: acc)
    | Id d :: rest when d.[0] = '.' ->
      let d = lc d in
      let args () = List.map expr_of_toks (split_top "," rest) in
      let st = match d with
        | ".text" -> [ Section (".text", "ax") ]
        | ".data" -> [ Section (".data", "aw") ]
        | ".bss" -> [ Section (".bss", "aw") ]
        | ".section" ->
          (match split_top "," rest with
           | name :: more ->
             let name = String.concat "" (List.map (function Id s -> s | P s -> s | N n -> Int64.to_string n | Str s -> s | Fl f -> string_of_float f) name) in
             let flags = match more with (Str f :: _) :: _ -> f
                                       | _ -> if starts_with ".text" name then "ax"
                                         else if starts_with ".rodata" name then "a" else "aw" in
             [ Section (name, flags) ]
           | [] -> fail ".section needs a name")
        | ".globl" | ".global" ->
          List.map (function [ Id s ] -> Global s | _ -> fail "bad .globl") (split_top "," rest)
        | ".equ" | ".set" ->
          (match split_top "," rest with
           | [ [ Id n ]; e ] -> [ Equ (n, expr_of_toks e) ] | _ -> fail "bad %s" d)
        | ".ascii" | ".asciz" | ".string" ->
          List.map (function [ Str s ] -> Ascii (s, d <> ".ascii") | _ -> fail "bad %s" d) (split_top "," rest)
        | ".zero" -> [ Space (List.hd (args ()), 0) ]
        | ".skip" | ".space" ->
          (match args () with [ n ] -> [ Space (n, 0) ]
                            | [ n; f ] -> [ Space (n, const_int f land 255) ] | _ -> fail "bad %s" d)
        | ".align" | ".balign" | ".p2align" ->
          let v = match split_top "," rest with
            | t :: _ when t <> [] -> const_int (expr_of_toks t) | _ -> fail "bad %s" d in
          let bytes = if d = ".p2align" then 1 lsl v else v in
          if not (is_pow2 bytes) then fail "alignment not a power of 2";
          (* ".p2align 4,,7" leaves the fill empty *)
          let raw = split_top "," rest in
          let fill = match List.nth_opt raw 1 with Some [] | None -> None | Some t -> Some (const_int (expr_of_toks t)) in
          (* a maximum of 0 means "no maximum" in gas *)
          let maxs = match List.nth_opt raw 2 with Some [] | None -> None
                                                 | Some t -> (match const_int (expr_of_toks t) with 0 -> None | m -> Some m) in
          [ Align (bytes, fill, maxs) ]
        | ".double" | ".float" ->
          let conv = function
            | [ Fl f ] -> f | [ P "-"; Fl f ] -> -. f | [ P "+"; Fl f ] -> f
            | [ N n ] -> Int64.to_float n | [ P "-"; N n ] -> -. (Int64.to_float n)
            | _ -> fail "bad floating point value" in
          let vals = List.map conv (split_top "," rest) in
          if d = ".double" then [ Data (8, List.map (fun f -> Num (Int64.bits_of_float f)) vals) ]
          else [ Data (4, List.map (fun f -> Num (Int64.of_int32 (Int32.bits_of_float f))) vals) ]
        | ".att_syntax" -> fail "AT&T syntax is not supported (use .intel_syntax noprefix)"
        | d when List.mem_assoc d data_dirs -> [ Data (List.assoc d data_dirs, args ()) ]
        | d when List.mem d ignored_dirs -> []
        | d -> fail "unknown directive %s" d in
      List.rev_append acc st
    | Id m :: rest ->
      let rec pre ps = function
        | Id p :: rest when List.mem (lc p) prefixes -> pre (lc p :: ps) rest
        | toks -> List.rev ps, toks in
      let ps, toks = pre [] (Id m :: rest) in
      (match toks with
       | [] -> (* lone prefix, e.g. "lock" on its own line *)
         List.rev (Insn { prefixes = []; mnem = List.hd (List.rev ps); ops = []; line = lineno } :: acc)
       | Id m :: rest ->
         let ops = List.map parse_operand (split_top "," rest) in
         List.rev (Insn { prefixes = ps; mnem = lc m; ops; line = lineno } :: acc)
       | _ -> fail "expected mnemonic")
    | _ -> fail "syntax error" in
  go toks []

let parse_program (src : string) : (int * stmt) list =
  (* tail-recursive throughout: sources can have millions of lines *)
  let acc = ref [] in
  List.iteri (fun i line ->
      let line = strip_comment line in
      List.iter (fun part ->
          let sts = try parse_stmt (i + 1) part with Error m -> fail "line %d: %s" (i + 1) m in
          List.iter (fun s -> acc := (i + 1, s) :: !acc) sts) (split_statements line))
    (String.split_on_char '\n' src);
  List.rev !acc
