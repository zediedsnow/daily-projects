\ Production planning with set-up costs, batch sizes and capacity:
\ open a line (binary) to make anything on it; products come in whole batches.
Maximize
 profit: 120 p1 + 95 p2 + 210 p3 + 70 p4 + 160 p5 - 900 open_a - 700 open_b - 1100 open_c - 30 overtime
Subject To
 lineA:   4 p1 + 3 p2 + 6 p5 - 160 open_a <= 0
 lineB:   5 p3 + 2 p4 - 140 open_b <= 0
 lineC:   3 p1 + 4 p3 + 5 p5 - 150 open_c <= 0
 labor:   2 p1 + 2 p2 + 3 p3 + p4 + 4 p5 - overtime <= 120
 steel:   3 p1 + p2 + 5 p3 + 2 p4 + 3 p5 <= 190
 demand3: p3 <= 18
 mix:     p4 - 2 p2 >= 0
 onefar:  open_a + open_b + open_c <= 2
Bounds
 overtime <= 40
 p1 <= 25
 p2 <= 30
 p4 <= 40
 p5 <= 15
General
 p1 p2 p3 p4 p5
Binary
 open_a open_b open_c
End
