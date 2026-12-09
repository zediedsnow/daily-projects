-- | Parser and elaborator for the warden modelling language.
--
-- Surface syntax has constants, arrays, parameterised rules and bounded
-- quantifiers; elaboration expands all of these statically into the flat
-- core 'Model' (scalar variables, rule instances, CTL over plain expressions).
module Parse (parseModel, parseModelWith, foldExpr) where

import Control.Monad
import Data.List (intercalate, nub, sort)
import qualified Data.Map.Strict as M
import Data.Maybe (fromMaybe)
import Text.Parsec
import Text.Parsec.Expr
import qualified Text.Parsec.Token as T
import Text.Parsec.Language (emptyDef)
import Text.Parsec.String (Parser)
import Data.Functor.Identity (Identity)

import Model

-- surface syntax ------------------------------------------------------------

data SExpr
  = SInt Int
  | SName String
  | SIndex String SExpr
  | SBin Op SExpr SExpr
  | SNot SExpr
  | SNeg SExpr
  | SIte SExpr SExpr SExpr
  | SBig String String SExpr SExpr SExpr   -- forall/exists/count/sum i : lo..hi . body
  | STemp String SExpr                     -- AG AF AX EG EF EX
  | SUntil Char SExpr SExpr                -- A[ p U q ] / E[ p U q ]
  | SDeadlock
  deriving Show

data SType = STBool | STRange SExpr SExpr | STEnum [String]

data Decl
  = DConst String SExpr
  | DDefine String SExpr
  | DVar String (Maybe (SExpr, SExpr)) SType (Maybe SExpr)
  | DInit SExpr
  | DRule String [(String, SExpr, SExpr)] (Maybe SExpr) [((String, Maybe SExpr), SExpr)]
  | DFair [(Bool, [(String, Maybe [SExpr])])]
  | DJustice String SExpr
  | DSpec (Maybe String) String SExpr

-- lexer ------------------------------------------------------------------

lexer :: T.TokenParser ()
lexer = T.makeTokenParser emptyDef
  { T.commentLine = "--"
  , T.commentStart = "/*"
  , T.commentEnd = "*/"
  , T.identStart = letter <|> char '_'
  , T.identLetter = alphaNum <|> char '_' <|> char '\''
  , T.opStart = oneOf ".=<>-!&|:+*/%"
  , T.opLetter = oneOf ".=<>-!&|:+*/%"
  , T.reservedNames =
      [ "const", "define", "var", "init", "rule", "when", "do", "skip", "fair", "justice", "spec"
      , "bool", "true", "false", "if", "then", "else", "forall", "exists", "count", "sum"
      , "deadlock", "AG", "AF", "AX", "EG", "EF", "EX", "A", "E", "U" ]
  , T.reservedOpNames =
      [ "..", ".", "=", "!=", "<", "<=", ">", ">=", "+", "-", "*", "/", "%", "&", "|"
      , "->", "<->", "!", ":=", ":" ]
  , T.caseSensitive = True
  }

ident :: Parser String
ident = T.identifier lexer
reserved, rop :: String -> Parser ()
reserved = T.reserved lexer
rop = T.reservedOp lexer
parens, brackets, braces :: Parser a -> Parser a
parens = T.parens lexer
brackets = T.brackets lexer
braces = T.braces lexer
comma :: Parser String
comma = T.comma lexer

-- expressions ------------------------------------------------------------------

-- Two layers: comparisons over arithmetic, then Boolean connectives. Temporal
-- prefix operators take a whole comparison as operand, so "AF x = 3 & y"
-- reads as "(AF (x = 3)) & y".
sexpr :: Parser SExpr
sexpr = buildExpressionParser table cmpExpr <?> "expression"
  where
    table =
      [ [bin "&" And AssocLeft]
      , [bin "|" Or AssocLeft]
      , [bin "->" Imp AssocRight]
      , [bin "<->" Iff AssocLeft]
      ]

bin :: String -> Op -> Assoc -> Operator String () Identity SExpr
bin name op assoc = Infix (rop name >> return (SBin op)) assoc

-- range bounds: arithmetic only, so "0..2 = 0" is a range followed by "= 0"
arith :: Parser SExpr
arith = buildExpressionParser (take 2 arithTable) unary

arithTable :: [[Operator String () Identity SExpr]]
arithTable =
  [ [bin "*" Mul AssocLeft, bin "/" Div AssocLeft, bin "%" Mod AssocLeft]
  , [bin "+" Add AssocLeft, bin "-" Sub AssocLeft] ]

cmpExpr :: Parser SExpr
cmpExpr = buildExpressionParser table unary
  where
    table = arithTable ++
      [ [ bin "=" Eq AssocNone, bin "!=" Ne AssocNone, bin "<" Lt AssocNone
        , bin "<=" Le AssocNone, bin ">" Gt AssocNone, bin ">=" Ge AssocNone ]
      ]

unary :: Parser SExpr
unary = (rop "!" >> SNot <$> unary)
    <|> (rop "-" >> SNeg <$> unary)
    <|> choice [ reserved t >> STemp t <$> cmpExpr | t <- ["AG", "AF", "AX", "EG", "EF", "EX"] ]
    <|> atom

atom :: Parser SExpr
atom = choice
  [ SInt . fromInteger <$> T.natural lexer
  , reserved "true" >> return (SInt 1)
  , reserved "false" >> return (SInt 0)
  , reserved "deadlock" >> return SDeadlock
  , parens sexpr
  , do reserved "if"; c <- sexpr; reserved "then"; a <- sexpr; reserved "else"; b <- sexpr
       return (SIte c a b)
  , big "forall", big "exists", big "count", big "sum"
  , until' 'A' "A", until' 'E' "E"
  , do n <- ident
       ix <- optionMaybe (brackets sexpr)
       return (maybe (SName n) (SIndex n) ix)
  ]
  where
    big kw = do
      reserved kw
      i <- ident; rop ":"; lo <- arith; rop ".."; hi <- arith; rop "."
      SBig kw i lo hi <$> sexpr
    until' c kw = do
      reserved kw
      brackets $ do p <- sexpr; reserved "U"; q <- sexpr; return (SUntil c p q)

-- declarations ----------------------------------------------------------------

decl :: Parser Decl
decl = choice
  [ do reserved "const"; n <- ident; rop "="; DConst n <$> sexpr
  , do reserved "define"; n <- ident; rop "="; DDefine n <$> sexpr
  , do reserved "var"; n <- ident
       rng <- optionMaybe (brackets ((,) <$> arith <*> (rop ".." >> arith)))
       rop ":"; ty <- styp
       ini <- optionMaybe (rop "=" >> sexpr)
       return (DVar n rng ty ini)
  , reserved "init" >> DInit <$> sexpr
  , do reserved "rule"; n <- ident
       ps <- option [] (parens (param `sepBy1` comma))
       g <- optionMaybe (reserved "when" >> sexpr)
       reserved "do"
       as <- (reserved "skip" >> return []) <|> (assign `sepBy1` (comma <|> T.semi lexer))
       return (DRule n ps g as)
  , reserved "fair" >> DFair <$> (fairItem `sepBy1` comma)
  , do reserved "justice"; (txt, e) <- withText sexpr; return (DJustice txt e)
  , do reserved "spec"
       nm <- optionMaybe (try (ident <* rop ":"))
       (txt, f) <- withText sexpr
       return (DSpec nm txt f)
  ]
  where
    styp = (reserved "bool" >> return STBool)
       <|> (STEnum <$> braces (ident `sepBy1` comma))
       <|> (STRange <$> arith <*> (rop ".." >> arith))
    param = do i <- ident; rop ":"; lo <- arith; rop ".."; hi <- arith; return (i, lo, hi)
    assign = do n <- ident; ix <- optionMaybe (brackets sexpr); rop ":="; e <- sexpr
                return ((n, ix), e)
    ruleRef = do n <- ident; as <- optionMaybe (parens (sexpr `sepBy1` comma)); return (n, as)
    fairItem = ((,) True <$> braces (ruleRef `sepBy1` comma)) <|> ((\r -> (False, [r])) <$> ruleRef)

withText :: Parser a -> Parser (String, a)
withText p = do
  s0 <- getInput
  x <- p
  s1 <- getInput
  let raw = take (length s0 - length s1) s0
  return (unwords (words (stripComments raw)), x)
  where stripComments = unlines . map (cut) . lines
        cut l = case breakOn "--" l of (a, _) -> a
        breakOn pat s = go "" s
          where go acc r@(c:cs) | take (length pat) r == pat = (reverse acc, r)
                                | otherwise = go (c:acc) cs
                go acc [] = (reverse acc, [])

modelP :: Parser [Decl]
modelP = T.whiteSpace lexer *> many decl <* eof

-- elaboration -------------------------------------------------------------------

data VarRef = Scalar Int | Arr Int [Int]   -- array: low index, flat variable ids

data Env = Env
  { eStatic :: M.Map String Int      -- constants and bound parameters
  , eVars :: M.Map String VarRef
  , eEnum :: M.Map String Int
  , eDefs :: M.Map String SExpr
  }

type El = Either String

foldExpr :: Expr -> Expr
foldExpr e = case e of
  Bin op a b -> case (foldExpr a, foldExpr b) of
    (Lit x, Lit y) -> Lit (applyOp op x y)
    (a', b') -> Bin op a' b'
  Not a -> case foldExpr a of Lit x -> Lit (if x == 0 then 1 else 0); a' -> Not a'
  Neg a -> case foldExpr a of Lit x -> Lit (negate x); a' -> Neg a'
  Ite c a b -> case foldExpr c of
    Lit x -> if x /= 0 then foldExpr a else foldExpr b
    c' -> Ite c' (foldExpr a) (foldExpr b)
  _ -> e

elabExpr :: Env -> SExpr -> El Expr
elabExpr env = fmap foldExpr . go
  where
    go s = case s of
      SInt k -> return (Lit k)
      SDeadlock -> return Deadlock
      SName n
        | Just k <- M.lookup n (eStatic env) -> return (Lit k)
        | Just d <- M.lookup n (eDefs env) -> elabExpr env d
        | Just k <- M.lookup n (eEnum env) -> return (Lit k)
        | Just (Scalar i) <- M.lookup n (eVars env) -> return (V i)
        | Just (Arr _ _) <- M.lookup n (eVars env) -> Left ("array " ++ n ++ " used without an index")
        | otherwise -> Left ("unknown name " ++ n)
      SIndex n ix -> do
        k <- staticInt env ix
        case M.lookup n (eVars env) of
          Just (Arr lo ids)
            | k >= lo && k < lo + length ids -> return (V (ids !! (k - lo)))
            | otherwise -> Left ("index " ++ show k ++ " out of range for " ++ n)
          _ -> Left (n ++ " is not an array")
      SBin op a b -> Bin op <$> go a <*> go b
      SNot a -> Not <$> go a
      SNeg a -> Neg <$> go a
      SIte c a b -> Ite <$> go c <*> go a <*> go b
      SBig kw i lo hi body -> do
        l <- staticInt env lo; h <- staticInt env hi
        parts <- forM [l .. h] $ \k -> elabExpr (bind i k env) body
        return $ case kw of
          "forall" -> if null parts then Lit 1 else foldr1 (Bin And) parts
          "exists" -> if null parts then Lit 0 else foldr1 (Bin Or) parts
          "count" -> foldr (\p acc -> Bin Add (Ite p (Lit 1) (Lit 0)) acc) (Lit 0) parts
          _ -> foldr (Bin Add) (Lit 0) parts
      STemp t _ -> Left ("temporal operator " ++ t ++ " outside a spec")
      SUntil c _ _ -> Left ("temporal operator " ++ [c] ++ "[.. U ..] outside a spec")

bind :: String -> Int -> Env -> Env
bind i k env = env { eStatic = M.insert i k (eStatic env) }

staticInt :: Env -> SExpr -> El Int
staticInt env s = do
  e <- elabExpr env s
  case e of
    Lit k -> return k
    _ -> Left "expected a constant expression"

-- inline defines (for the temporal check only)
expandDefs :: Env -> SExpr -> SExpr
expandDefs env = go (8 :: Int)
  where
    go 0 e = e
    go k e = case e of
      SName n | Just d <- M.lookup n (eDefs env), not (M.member n (eStatic env)) -> go (k - 1) d
      SBin op a b -> SBin op (go k a) (go k b)
      SNot a -> SNot (go k a)
      SNeg a -> SNeg (go k a)
      SIte a b c -> SIte (go k a) (go k b) (go k c)
      SBig kw i lo hi b -> SBig kw i lo hi (go k b)
      STemp t a -> STemp t (go k a)
      SUntil c a b -> SUntil c (go k a) (go k b)
      _ -> e

hasTemporal :: SExpr -> Bool
hasTemporal s = case s of
  STemp _ _ -> True
  SUntil {} -> True
  SBin _ a b -> hasTemporal a || hasTemporal b
  SNot a -> hasTemporal a
  SNeg a -> hasTemporal a
  SIte a b c -> any hasTemporal [a, b, c]
  SBig _ _ _ _ b -> hasTemporal b
  _ -> False

elabCTL :: Env -> SExpr -> El CTL
elabCTL env (SName n)
  | Just d <- M.lookup n (eDefs env), not (M.member n (eStatic env)) = elabCTL env d
elabCTL env s
  | not (hasTemporal (expandDefs env s)) = CA <$> elabExpr env s
  | otherwise = case s of
      STemp t a -> do
        f <- elabCTL env a
        return $ case t of
          "AG" -> CAG f; "AF" -> CAF f; "AX" -> CAX f
          "EG" -> CEG f; "EF" -> CEF f; _ -> CEX f
      SUntil c a b -> do
        fa <- elabCTL env a; fb <- elabCTL env b
        return (if c == 'A' then CAU fa fb else CEU fa fb)
      SNot a -> CNot <$> elabCTL env a
      SBin And a b -> CAnd <$> elabCTL env a <*> elabCTL env b
      SBin Or a b -> COr <$> elabCTL env a <*> elabCTL env b
      SBin Imp a b -> COr <$> (CNot <$> elabCTL env a) <*> elabCTL env b
      SBin Iff a b -> do
        fa <- elabCTL env a; fb <- elabCTL env b
        return (COr (CAnd fa fb) (CAnd (CNot fa) (CNot fb)))
      SBig "forall" i lo hi body -> bigC CAnd (CA (Lit 1)) i lo hi body
      SBig "exists" i lo hi body -> bigC COr (CA (Lit 0)) i lo hi body
      _ -> Left "temporal operators may only be combined with ! & | -> <-> forall exists"
  where
    bigC op unit i lo hi body = do
      l <- staticInt env lo; h <- staticInt env hi
      parts <- forM [l .. h] $ \k -> elabCTL (bind i k env) body
      return (if null parts then unit else foldr1 op parts)

elaborate :: M.Map String Int -> [Decl] -> El Model
elaborate overrides ds = do
  -- pass 1: constants, enums and variables in declaration order
  let step (env, vars, inits) d = case d of
        DConst n e -> do
          k <- maybe (staticInt env e) return (M.lookup n overrides)
          return (env { eStatic = M.insert n k (eStatic env) }, vars, inits)
        DDefine n e -> return (env { eDefs = M.insert n e (eDefs env) }, vars, inits)
        DVar n rng ty ini -> do
          (lo, hi, kind, lits) <- case ty of
            STBool -> return (0, 1, KBool, [])
            STRange a b -> do
              x <- staticInt env a; y <- staticInt env b
              when (y < x) (Left ("empty range for " ++ n))
              when (y - x > 4095) (Left ("domain of " ++ n ++ " is too large"))
              return (x, y, KInt, [])
            STEnum ns -> do
              when (nub ns /= ns) (Left ("repeated enum value in " ++ n))
              return (0, length ns - 1, KEnum ns, zip ns [0 ..])
          env1 <- foldM (\en (l, k) -> case M.lookup l (eEnum en) of
                            Just k' | k' /= k -> Left ("enum value " ++ l ++ " has different positions in two enums")
                            _ -> return en { eEnum = M.insert l k (eEnum en) }) env lits
          let base = length vars
          case rng of
            Nothing -> do
              let v = VarInfo n lo hi kind
                  env2 = env1 { eVars = M.insert n (Scalar base) (eVars env1) }
              ini' <- maybe (return []) (\e -> (: []) . Bin Eq (V base) <$> elabExpr env2 e) ini
              return (env2, vars ++ [v], inits ++ ini')
            Just (a, b) -> do
              x <- staticInt env1 a; y <- staticInt env1 b
              when (y < x) (Left ("empty index range for " ++ n))
              let ids = [base .. base + (y - x)]
                  vs = [ VarInfo (n ++ "[" ++ show k ++ "]") lo hi kind | k <- [x .. y] ]
                  env2 = env1 { eVars = M.insert n (Arr x ids) (eVars env1) }
              ini' <- case ini of
                Nothing -> return []
                Just e -> forM ids $ \i ->
                  Bin Eq (V i) <$> elabExpr env2 e
              return (env2, vars ++ vs, inits ++ ini')
        _ -> return (env, vars, inits)
  (env, vars, varInits) <- foldM step (Env M.empty M.empty M.empty M.empty, [], []) ds
  inits <- forM [ e | DInit e <- ds ] (elabExpr env)
  -- rules
  rules <- fmap concat . forM [ d | d@DRule {} <- ds ] $ \(DRule n ps g as) -> do
    ranges <- forM ps $ \(i, lo, hi) -> do
      l <- staticInt env lo; h <- staticInt env hi
      return [ (i, k) | k <- [l .. h] ]
    forM (sequence ranges) $ \binding -> do
      let env' = foldr (uncurry bind) env binding
          inst = if null ps then n else n ++ "(" ++ intercalate "," (map (show . snd) binding) ++ ")"
      guard' <- maybe (return (Lit 1)) (elabExpr env') g
      assigns <- forM as $ \((x, ix), e) -> do
        lhs <- elabExpr env' (maybe (SName x) (SIndex x) ix)
        i <- case lhs of
          V i -> return i
          _ -> Left ("cannot assign to " ++ x)
        rhs <- elabExpr env' e
        return (i, rhs)
      let lhss = map fst assigns
      when (nub lhss /= lhss) (Left ("rule " ++ inst ++ " assigns a variable twice"))
      when (exprUsesDeadlock guard' || any (exprUsesDeadlock . snd) assigns)
        (Left ("'deadlock' may only be used in specs (rule " ++ inst ++ ")"))
      return (Rule inst n guard' assigns)
  let names = map rName rules
  when (nub names /= names) (Left "duplicate rule names")
  -- fairness
  fairs <- fmap concat . forM [ d | d <- ds, isFairDecl d ] $ \d -> case d of
    DJustice txt e -> do
      e' <- elabExpr env e
      return [Justice txt e']
    DFair items -> fmap concat . forM items $ \(grouped, grp) -> do
      idss <- forM grp $ \(n, margs) -> case margs of
        Nothing -> case [ i | (i, r) <- zip [0 ..] rules, rBase r == n ] of
          [] -> Left ("fair: unknown rule " ++ n)
          is -> return is
        Just args -> do
          ks <- mapM (staticInt env) args
          let inst = n ++ "(" ++ intercalate "," (map show ks) ++ ")"
          case [ i | (i, r) <- zip [0 ..] rules, rName r == inst ] of
            [i] -> return [i]
            _ -> Left ("fair: unknown rule instance " ++ inst)
      return $ if not grouped
        then [ FairRules (rName (rules !! i)) [i] | i <- concat idss ]   -- one constraint per instance
        else let is = sort (nub (concat idss))
             in [FairRules ("{" ++ intercalate ", " (map (rName . (rules !!)) is) ++ "}") is]
    _ -> return []
  specs <- forM (zip [1 :: Int ..] [ (nm, txt, f) | DSpec nm txt f <- ds ]) $ \(k, (nm, txt, f)) -> do
    c <- elabCTL env f
    return (Spec (fromMaybe ("spec" ++ show k) nm) txt c)
  when (null vars) (Left "model has no variables")
  when (any exprUsesDeadlock (varInits ++ inits)) (Left "'deadlock' may only be used in specs")
  let allInits = varInits ++ inits
      initE = if null allInits then Lit 1 else foldr1 (Bin And) allInits
  return (Model vars (foldExpr initE) rules fairs specs)
  where
    isFairDecl (DFair _) = True
    isFairDecl (DJustice _ _) = True
    isFairDecl _ = False

parseModel :: FilePath -> String -> Either String Model
parseModel = parseModelWith M.empty

-- | Parse with some constants overridden (e.g. the size N of a model family).
parseModelWith :: M.Map String Int -> FilePath -> String -> Either String Model
parseModelWith ov path src = case parse modelP path src of
  Left err -> Left (show err)
  Right ds -> do
    let known = [ n | DConst n _ <- ds ]
    case [ n | n <- M.keys ov, n `notElem` known ] of
      (n : _) -> Left ("--set: no constant named " ++ n)
      [] -> elaborate ov ds
