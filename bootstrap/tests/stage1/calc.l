/* Stage 1 test: the flex scanner of calc.y. */
%option noyywrap nounput noinput
%{
#include <stdlib.h>
#include "calc.tab.h"
%}
%%
[0-9]+  { yylval = strtol(yytext, NULL, 10); return NUM; }
[ \t]   ;
\n|.    { return yytext[0]; }
%%
