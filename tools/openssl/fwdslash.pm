package fwdslash;
# MSYS perl runs perlasm's output pipes through sh, which eats backslashes: use forward slashes in paths.
s{\\}{/}g for @ARGV;
$0 =~ s{\\}{/}g;
1;
