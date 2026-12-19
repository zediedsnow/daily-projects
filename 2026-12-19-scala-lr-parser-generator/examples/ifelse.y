/* Dangling else, an ambiguous expression grammar resolved by precedence, and a nonassociative
   comparison operator. */
%token IF THEN ELSE ID NUM
%nonassoc '<'
%left '+'
%left '*'
%%
stmt: IF expr THEN stmt
    | IF expr THEN stmt ELSE stmt
    | ID '=' expr
    ;
expr: expr '+' expr | expr '*' expr | expr '<' expr | ID | NUM ;
