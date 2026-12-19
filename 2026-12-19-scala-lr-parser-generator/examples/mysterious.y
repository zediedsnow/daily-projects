/* The textbook grammar that is LR(1) but not LALR(1): merging the two states that contain
   "A: c ." and "B: c ." creates a reduce/reduce conflict that canonical LR(1) does not have. */
%token a b c d e
%%
S: a A d | b B d | a B e | b A e ;
A: c ;
B: c ;
