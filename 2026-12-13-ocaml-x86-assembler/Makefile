# anvil: x86-64 assembler + disassembler in OCaml (stdlib only)
OCAMLOPT = ocamlopt
WARN     = -w +a-4-9-26-27-32-35-37-40-41-42-44-45-69-70
LIB      = types.ml parse.ml encode.ml asm.ml elf.ml disasm.ml

all: anvil fuzz

anvil: $(LIB) main.ml
	$(OCAMLOPT) $(WARN) -o $@ $(LIB) main.ml

fuzz: $(LIB) fuzz.ml
	$(OCAMLOPT) $(WARN) -I +unix unix.cmxa -o $@ $(LIB) fuzz.ml

examples: anvil
	mkdir -p build
	for e in mandel sieve bf; do ./anvil examples/$$e.s -o build/$$e || exit 1; done

test: anvil fuzz examples
	sh tests/run.sh

clean:
	rm -rf anvil fuzz build *.cm[iox] *.o

.PHONY: all examples test clean
