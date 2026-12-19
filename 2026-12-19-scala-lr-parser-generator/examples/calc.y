/* The calculator from `lathe calc`: precedence, associativity and a %prec unary minus. */
%token NUM
%left '+' '-'
%left '*' '/' '%'
%precedence NEG
%right '^'
%%
input: exp ;
exp: exp '+' exp | exp '-' exp | exp '*' exp | exp '/' exp | exp '%' exp
   | '-' exp %prec NEG | exp '^' exp | '(' exp ')' | NUM ;
