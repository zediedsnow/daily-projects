-- | The flattened core model that both checkers consume: finite-domain
-- variables, guarded-command rules (interleaving semantics), fairness
-- constraints and CTL specifications.
module Model
  ( Expr(..), Op(..), CTL(..), VarInfo(..), Kind(..), Rule(..), Fair(..), Spec(..), Model(..)
  , evalExpr, applyOp, isTemporal, negCTL, ctlAtoms, exprUsesDeadlock
  , showExpr, showCTL, showValue, printModel
  ) where

import Data.List (intercalate)

data Op = Add | Sub | Mul | Div | Mod | Eq | Ne | Lt | Le | Gt | Ge | And | Or | Imp | Iff
  deriving (Eq, Show, Enum, Bounded)

-- | Integer-valued expressions; Booleans are 0/1 and any non-zero value is true.
data Expr
  = Lit Int
  | V Int                 -- flat variable index
  | Bin Op Expr Expr
  | Not Expr
  | Neg Expr
  | Ite Expr Expr Expr
  | Deadlock              -- "no rule is enabled" (specs only)
  deriving (Eq, Show)

data CTL
  = CA Expr
  | CNot CTL | CAnd CTL CTL | COr CTL CTL
  | CEX CTL | CEF CTL | CEG CTL | CEU CTL CTL
  | CAX CTL | CAF CTL | CAG CTL | CAU CTL CTL
  deriving (Eq, Show)

data Kind = KBool | KInt | KEnum [String] deriving (Eq, Show)

data VarInfo = VarInfo { vName :: String, vLo :: Int, vHi :: Int, vKind :: Kind }
  deriving (Eq, Show)

data Rule = Rule
  { rName    :: String          -- instance name, e.g. "enter(1)"
  , rBase    :: String          -- rule name without arguments
  , rGuard   :: Expr
  , rAssigns :: [(Int, Expr)]   -- parallel assignment, LHS distinct
  } deriving (Eq, Show)

-- | Weak fairness over a group of rule instances (if the group is enabled
-- continuously it is eventually taken), or justice (infinitely often expr).
data Fair = FairRules String [Int] | Justice String Expr deriving (Eq, Show)

data Spec = Spec { sName :: String, sText :: String, sFormula :: CTL } deriving (Eq, Show)

data Model = Model
  { mVars  :: [VarInfo]
  , mInit  :: Expr
  , mRules :: [Rule]
  , mFair  :: [Fair]
  , mSpecs :: [Spec]
  } deriving (Eq, Show)

-- concrete semantics ---------------------------------------------------------

applyOp :: Op -> Int -> Int -> Int
applyOp op a b = case op of
  Add -> a + b
  Sub -> a - b
  Mul -> a * b
  Div -> if b == 0 then 0 else a `div` b
  Mod -> if b == 0 then 0 else a `mod` b
  Eq -> fromB (a == b)
  Ne -> fromB (a /= b)
  Lt -> fromB (a < b)
  Le -> fromB (a <= b)
  Gt -> fromB (a > b)
  Ge -> fromB (a >= b)
  And -> fromB (a /= 0 && b /= 0)
  Or -> fromB (a /= 0 || b /= 0)
  Imp -> fromB (a == 0 || b /= 0)
  Iff -> fromB ((a /= 0) == (b /= 0))
  where fromB c = if c then 1 else 0

evalExpr :: (Int -> Int) -> Bool -> Expr -> Int
evalExpr env dl = go
  where
    go (Lit k) = k
    go (V i) = env i
    go (Bin op a b) = applyOp op (go a) (go b)
    go (Not a) = if go a == 0 then 1 else 0
    go (Neg a) = negate (go a)
    go (Ite c a b) = if go c /= 0 then go a else go b
    go Deadlock = if dl then 1 else 0

exprUsesDeadlock :: Expr -> Bool
exprUsesDeadlock e = case e of
  Deadlock -> True
  Bin _ a b -> exprUsesDeadlock a || exprUsesDeadlock b
  Not a -> exprUsesDeadlock a
  Neg a -> exprUsesDeadlock a
  Ite a b c -> any exprUsesDeadlock [a, b, c]
  _ -> False

isTemporal :: CTL -> Bool
isTemporal f = case f of
  CA _ -> False
  CNot a -> isTemporal a
  CAnd a b -> isTemporal a || isTemporal b
  COr a b -> isTemporal a || isTemporal b
  _ -> True

ctlAtoms :: CTL -> [Expr]
ctlAtoms f = case f of
  CA e -> [e]
  CNot a -> ctlAtoms a
  CAnd a b -> ctlAtoms a ++ ctlAtoms b
  COr a b -> ctlAtoms a ++ ctlAtoms b
  CEX a -> ctlAtoms a; CEF a -> ctlAtoms a; CEG a -> ctlAtoms a
  CAX a -> ctlAtoms a; CAF a -> ctlAtoms a; CAG a -> ctlAtoms a
  CEU a b -> ctlAtoms a ++ ctlAtoms b
  CAU a b -> ctlAtoms a ++ ctlAtoms b

-- | Push one negation inwards (to existential form where possible).
negCTL :: CTL -> CTL
negCTL f = case f of
  CA e -> CA (Not e)
  CNot a -> a
  CAnd a b -> COr (negCTL a) (negCTL b)
  COr a b -> CAnd (negCTL a) (negCTL b)
  CEX a -> CAX (negCTL a)
  CAX a -> CEX (negCTL a)
  CEF a -> CAG (negCTL a)
  CAG a -> CEF (negCTL a)
  CEG a -> CAF (negCTL a)
  CAF a -> CEG (negCTL a)
  CAU a b -> let na = negCTL a; nb = negCTL b
             in COr (CEU nb (CAnd na nb)) (CEG nb)
  CEU _ _ -> CNot f

-- printing ---------------------------------------------------------------------

opText :: Op -> String
opText op = case op of
  Add -> "+"; Sub -> "-"; Mul -> "*"; Div -> "/"; Mod -> "%"
  Eq -> "="; Ne -> "!="; Lt -> "<"; Le -> "<="; Gt -> ">"; Ge -> ">="
  And -> "&"; Or -> "|"; Imp -> "->"; Iff -> "<->"

-- | Fully parenthesised, re-parsable.
showExpr :: [VarInfo] -> Expr -> String
showExpr vs = go
  where
    go (Lit k) = if k < 0 then "(" ++ show k ++ ")" else show k
    go (V i) = vName (vs !! i)
    go (Bin op a b) = "(" ++ go a ++ " " ++ opText op ++ " " ++ go b ++ ")"
    go (Not a) = "(!" ++ go a ++ ")"
    go (Neg a) = "(-" ++ go a ++ ")"
    go (Ite c a b) = "(if " ++ go c ++ " then " ++ go a ++ " else " ++ go b ++ ")"
    go Deadlock = "deadlock"

showCTL :: [VarInfo] -> CTL -> String
showCTL vs = go
  where
    go f = case f of
      CA e -> showExpr vs e
      CNot a -> "(!" ++ go a ++ ")"
      CAnd a b -> "(" ++ go a ++ " & " ++ go b ++ ")"
      COr a b -> "(" ++ go a ++ " | " ++ go b ++ ")"
      CEX a -> "EX " ++ go a
      CEF a -> "EF " ++ go a
      CEG a -> "EG " ++ go a
      CAX a -> "AX " ++ go a
      CAF a -> "AF " ++ go a
      CAG a -> "AG " ++ go a
      CEU a b -> "E[" ++ go a ++ " U " ++ go b ++ "]"
      CAU a b -> "A[" ++ go a ++ " U " ++ go b ++ "]"

showValue :: VarInfo -> Int -> String
showValue v x = case vKind v of
  KBool -> if x /= 0 then "T" else "F"
  KInt -> show x
  KEnum names -> if x >= 0 && x < length names then names !! x else show x

-- | Print a flat model in the input language (used for parser round trips).
printModel :: Model -> String
printModel m = unlines $
  [ "var " ++ vName v ++ " : " ++ dom v | v <- vs ] ++
  [ "init " ++ showExpr vs (mInit m) ] ++
  [ "rule " ++ rName r ++ " when " ++ showExpr vs (rGuard r) ++ " do " ++
      (if null (rAssigns r) then "skip"
       else intercalate ", " [ vName (vs !! i) ++ " := " ++ showExpr vs e | (i, e) <- rAssigns r ])
  | r <- mRules m ] ++
  map fairLine (mFair m) ++
  [ "spec " ++ sName s ++ " : " ++ showCTL vs (sFormula s) | s <- mSpecs m ]
  where
    vs = mVars m
    dom v = case vKind v of
      KBool -> "bool"
      KInt -> num (vLo v) ++ ".." ++ num (vHi v)
      KEnum ns -> "{" ++ intercalate ", " ns ++ "}"
    num k = if k < 0 then "(" ++ show k ++ ")" else show k
    fairLine (FairRules _ [i]) = "fair " ++ rName (mRules m !! i)
    fairLine (FairRules _ is) = "fair {" ++ intercalate ", " [ rName (mRules m !! i) | i <- is ] ++ "}"
    fairLine (Justice _ e) = "justice " ++ showExpr vs e
