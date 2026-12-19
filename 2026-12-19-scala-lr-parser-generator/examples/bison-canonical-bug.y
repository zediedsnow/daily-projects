/* GNU Bison 3.8.2 builds a wrong canonical LR(1) parser for this grammar.
 * The grammar is LR(1) and has no conflicts. "A C" is in the language (s -> n -> A n -> A C),
 * but Bison's canonical-lr parser rejects it. Its LALR and IELR parsers accept it, and so does
 * the parser that `lathe` builds with --lr=canonical-lr.
 * The trigger is the useless rule `x: B`, which sits between the two rules for n. Delete it, or
 * move it after them, and Bison's tables come out right.  Run: tests/bison_bug_repro.sh */
%define lr.type canonical-lr
%token A B C D
%%
s: A D | n ;
n: C ;
x: B ;
n: A n ;
