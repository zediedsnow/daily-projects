\ Cheapest week of meals meeting nutrient targets (illustrative numbers).
\ Variables are servings; prices in cents.
Minimize
 cost: 32 oats + 48 milk + 25 rice + 95 chicken + 60 lentils + 40 spinach + 22 banana + 75 cheese
Subject To
 kcal:     150 oats + 103 milk + 205 rice + 165 chicken + 230 lentils + 7 spinach + 105 banana + 113 cheese >= 14000
 protein:  5 oats + 8 milk + 4.3 rice + 31 chicken + 18 lentils + 0.9 spinach + 1.3 banana + 7 cheese >= 420
 fat_max:  2.5 oats + 2.4 milk + 0.4 rice + 3.6 chicken + 0.8 lentils + 0.1 spinach + 0.4 banana + 9.3 cheese <= 470
 fiber:    4 oats + 0.4 rice + 15.6 lentils + 0.7 spinach + 3.1 banana >= 210
 calcium:  20 oats + 300 milk + 16 rice + 15 chicken + 38 lentils + 30 spinach + 6 banana + 200 cheese >= 7000
 iron:     1.7 oats + 0.1 milk + 1.9 rice + 1 chicken + 6.6 lentils + 0.8 spinach + 0.3 banana + 0.2 cheese >= 126
 vitc:     9 spinach + 10.3 banana >= 630
 variety:  -0.5 oats - 0.5 milk - 0.5 rice - 0.5 chicken - 0.5 lentils - 0.5 spinach - 0.5 banana - 0.5 cheese + rice <= 0
Bounds
 oats <= 21
 milk <= 21
 chicken <= 14
 2 <= spinach <= 70
End
