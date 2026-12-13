(* anvil: x86-64 assembler + disassembler command line *)
open Types

let read_file path =
  let ic = open_in_bin path in
  let n = in_channel_length ic in
  let s = really_input_string ic n in close_in ic; s

let write_file ?(exec = false) path data =
  let oc = open_out_gen [ Open_wronly; Open_creat; Open_trunc; Open_binary ] (if exec then 0o755 else 0o644) path in
  output_string oc data; close_out oc

let usage () =
  prerr_string
    "anvil - an x86-64 assembler and disassembler\n\n\
     usage:\n\
    \  anvil prog.s -o prog        assemble and write a static ELF executable\n\
    \  anvil -c prog.s -o prog.o   assemble to an ELF relocatable object\n\
    \  anvil -d file               disassemble the code sections of an ELF file\n";
  exit 2

let () =
  let args = List.tl (Array.to_list Sys.argv) in
  let obj = ref false and out = ref None and dis = ref false and input = ref None in
  let rec go = function
    | "-c" :: r -> obj := true; go r
    | "-o" :: f :: r -> out := Some f; go r
    | "-d" :: r -> dis := true; go r
    | ("-h" | "--help") :: _ -> usage ()
    | f :: r -> input := Some f; go r
    | [] -> () in
  go args;
  let input = match !input with Some f -> f | None -> usage () in
  try
    if !dis then print_string (Disasm.disassemble_elf (read_file input))
    else begin
      let r = Asm.assemble (read_file input) in
      let default = Filename.remove_extension input ^ (if !obj then ".o" else "") in
      let out = Option.value !out ~default in
      if !obj then write_file out (Elf.write_object r)
      else write_file ~exec:true out (Elf.write_executable r)
    end
  with Error m -> Printf.eprintf "anvil: %s: %s\n" input m; exit 1
