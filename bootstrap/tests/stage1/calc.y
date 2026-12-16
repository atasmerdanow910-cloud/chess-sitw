/* Stage 1 test: a bison parser (with the flex scanner in calc.l) for integer
 * arithmetic, one expression per line. */
%{
#include <stdio.h>
int yylex(void);
static void yyerror(const char *s) { fprintf(stderr, "error: %s\n", s); }
%}
%define api.value.type {long}
%token NUM
%left '+' '-'
%left '*' '/'
%precedence NEG
%%
input: %empty | input line ;
line: '\n' | exp '\n' { printf("%ld\n", $1); } ;
exp: NUM
   | exp '+' exp { $$ = $1 + $3; }
   | exp '-' exp { $$ = $1 - $3; }
   | exp '*' exp { $$ = $1 * $3; }
   | exp '/' exp { $$ = $3 ? $1 / $3 : 0; }
   | '-' exp %prec NEG { $$ = -$2; }
   | '(' exp ')' { $$ = $2; }
   ;
%%
int main(void) { return yyparse(); }
