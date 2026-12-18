\ A small dense LP whose optimum is an "ugly" rational number:
\ the floating-point answer is a rounding of it, the certificate gives it exactly.
Minimize
 obj: 7 x1 + 11 x2 + 13 x3 + 17 x4 + 19 x5 + 23 x6
Subject To
 c1: 3 x1 + 5 x2 + 2 x3 + 7 x4 + 1 x5 + 4 x6 >= 10
 c2: 6 x1 + 1 x2 + 8 x3 + 3 x4 + 9 x5 + 2 x6 >= 13
 c3: 2 x1 + 9 x2 + 4 x3 + 1 x4 + 6 x5 + 8 x6 >= 17
 c4: 8 x1 + 3 x2 + 7 x3 + 9 x4 + 2 x5 + 5 x6 >= 19
 c5: 1 x1 + 7 x2 + 9 x3 + 2 x4 + 8 x5 + 3 x6 >= 23
 c6: 5 x1 + 2 x2 + 1 x3 + 8 x4 + 4 x5 + 9 x6 >= 29
End
