-- | Symbolic CTL model checking over BDDs.
--
-- Every state set is a BDD over the "current" copy of the state bits; the
-- transition relation is kept disjunctively partitioned (one relation per rule
-- instance), and each relation only mentions the next-state copies of the
-- variables its rule assigns, so pre- and post-images never touch unchanged
-- variables. Fairness (weak fairness on rule groups, justice on state
-- predicates) is handled with an Emerson-Lei style nested fixpoint, and
-- counterexamples/witnesses are extracted as finite paths or lassos.
module Symbolic
  ( Checker, State, Trace(..), Result(..)
  , newChecker, newCheckerWith, checkSpec, satSet, checkerStats, Stats(..)
  , stateSetToList, reachSet, initSet, setSize
  ) where

import Control.Monad
import Data.Array
import Data.Bits (testBit)
import qualified Data.IntMap.Strict as IM
import qualified Data.IntSet as IS
import qualified Data.Map.Strict as M
import Data.List (sortOn)
import Data.Maybe (fromMaybe)

import BDD
import Model

type State = [Int]

data RuleEnc = RuleEnc
  { reName :: String
  , reRel :: BDD           -- guard /\ next(assigned) = values, over cur + assigned next bits
  , reEn :: BDD            -- enabled: guard and every assigned value inside its domain
  , reMod :: IS.IntSet     -- current-state BDD variables of assigned model variables
  , reCubeCur :: BDD
  , reCubeNext :: BDD
  }

data FairEnc = FRules [Int] BDD | FJust BDD

data Checker = Checker
  { cMgr :: Manager
  , cModel :: Model
  , cVars :: Array Int VarInfo
  , cBits :: Array Int [Int]       -- current-state BDD variables per model var, MSB first
  , cCurVars :: [Int]
  , cValid :: BDD
  , cInit :: BDD
  , cReach :: BDD
  , cDepth :: Int
  , cRules :: Array Int RuleEnc
  , cDead :: BDD
  , cFairC :: [FairEnc]
  , cFair :: BDD                   -- states with a fair infinite path (Reach when unconstrained)
  , cVarMaps :: Array Int [(Int, BDD)]
  }

data Trace = Trace { tStart :: State, tSteps :: [(String, State)], tLoop :: Maybe Int }
data Result = Result { resHolds :: Bool, resTrace :: Maybe (String, Trace) }

data Stats = Stats
  { stBits :: Int, stReachable :: Integer, stDepth :: Int, stReachNodes :: Int
  , stTransNodes :: Int, stFairStates :: Integer, stDeadlocks :: Integer }

-- encoding --------------------------------------------------------------------

orderKey :: VarInfo -> Int
orderKey v = case break (== '[') (vName v) of
  (_, '[' : rest) | [(k, "]")] <- reads rest -> k
  _ -> minBound

bitsFor :: VarInfo -> Int
bitsFor v = length (takeWhile (< (vHi v - vLo v + 1)) (iterate (* 2) 1))

valEq :: Manager -> [Int] -> Int -> Int -> IO BDD
valEq m bits nb code = do
  lits <- forM (zip [0 ..] bits) $ \(k, b) ->
    if testBit code (nb - 1 - k) then var m b else nvar m b
  bandAll m (reverse lits)

type VMap = [(Int, BDD)]

truth :: Manager -> VMap -> IO BDD
truth m vm = borAll m [ c | (v, c) <- vm, v /= 0 ]

fromTruth :: Manager -> BDD -> IO VMap
fromTruth m t = do
  nt <- bnot m t
  return (filter ((/= 0) . snd) [(1, t), (0, nt)])

evalMap :: Manager -> Array Int [(Int, BDD)] -> BDD -> Expr -> IO VMap
evalMap m varMaps dead = go
  where
    go e = case e of
      Lit k -> return [(k, 1)]
      V i -> return (varMaps ! i)
      Deadlock -> fromTruth m dead
      Not a -> go a >>= truth m >>= bnot m >>= fromTruth m
      Neg a -> map (\(v, c) -> (negate v, c)) <$> go a
      Ite c a b -> do
        tc <- go c >>= truth m
        ntc <- bnot m tc
        ma <- go a; mb <- go b
        xs <- forM ma $ \(v, cd) -> (,) v <$> band m tc cd
        ys <- forM mb $ \(v, cd) -> (,) v <$> band m ntc cd
        merge (xs ++ ys)
      Bin op a b
        | op `elem` [And, Or, Imp, Iff] -> do
            ta <- go a >>= truth m; tb <- go b >>= truth m
            r <- case op of
              And -> band m ta tb
              Or -> bor m ta tb
              Imp -> bimp m ta tb
              _ -> biff m ta tb
            fromTruth m r
        | otherwise -> do
            ma <- go a; mb <- go b
            xs <- sequence [ (,) (applyOp op va vb) <$> band m ca cb | (va, ca) <- ma, (vb, cb) <- mb ]
            merge xs
    merge xs = do
      let step acc (v, c) = case M.lookup v acc of
            Nothing -> return (M.insert v c acc)
            Just c0 -> do c' <- bor m c0 c; return (M.insert v c' acc)
      mp <- foldM step M.empty (filter ((/= 0) . snd) xs)
      return (filter ((/= 0) . snd) (M.toList mp))

newChecker :: Manager -> Bool -> Model -> IO Checker
newChecker = newCheckerWith True

-- | @newCheckerWith interleave m useFair model@: with @interleave@ off, BDD
-- variables follow declaration order.
newCheckerWith :: Bool -> Manager -> Bool -> Model -> IO Checker
newCheckerWith interleave m useFair model = do
  let vs = mVars model
      n = length vs
      -- Variable order heuristic: array elements with the same index sit next
      -- to each other (fork[3] beside ph[3]); scalars come first.
      order = if not interleave then [0 .. n - 1]
              else map snd (sortOn fst [ (orderKey v, i) | (i, v) <- zip [0 :: Int ..] vs ])
      nbitsArr = listArray (0, n - 1) (map bitsFor vs) :: Array Int Int
      offs = scanl (+) 0 [ nbitsArr ! i | i <- order ]
      offArr = array (0, n - 1) (zip order offs) :: Array Int Int
      bitsArr = listArray (0, n - 1) [ [ 2 * (offArr ! i + k) | k <- [0 .. nbitsArr ! i - 1] ] | i <- [0 .. n - 1] ]
      varArr = listArray (0, n - 1) vs
  maps <- forM (zip [0 ..] vs) $ \(i, v) ->
    forM [vLo v .. vHi v] $ \x -> do
      c <- valEq m (bitsArr ! i) (bitsFor v) (x - vLo v)
      return (x, c)
  let varMaps = listArray (0, n - 1) maps
  valid <- bandAll m =<< mapM (borAll m . map snd) maps
  let ev = evalMap m varMaps 0      -- guards/init never mention deadlock
  initT <- ev (mInit model) >>= truth m
  initB <- band m valid initT
  rules <- forM (mRules model) $ \r -> do
    g <- ev (rGuard r) >>= truth m
    parts <- forM (rAssigns r) $ \(i, e) -> do
      vm <- ev e
      let v = varArr ! i
          inDom = [ (x, c) | (x, c) <- vm, x >= vLo v, x <= vHi v ]
          nextBits = map (+ 1) (bitsArr ! i)
      inR <- borAll m (map snd inDom)
      rel <- borAll m =<< forM inDom (\(x, c) -> valEq m nextBits (bitsFor v) (x - vLo v) >>= band m c)
      return (inR, rel)
    en <- bandAll m (g : map fst parts)
    rel <- bandAll m (g : map snd parts)
    let modCur = concat [ bitsArr ! i | (i, _) <- rAssigns r ]
    cc <- cube m modCur
    cn <- cube m (map (+ 1) modCur)
    return (RuleEnc (rName r) rel en (IS.fromList modCur) cc cn)
  let nr = length rules
      rulesArr = listArray (0, nr - 1) rules
  anyEn <- borAll m (map reEn rules)
  dead <- bdiff m valid anyEn
  let c0 = Checker m model varArr bitsArr (concatMap (bitsArr !) [0 .. n - 1]) valid initB 0 0
                   rulesArr dead [] 0 varMaps
  -- reachability by chaining: each rule's image is added to the set right
  -- away, so later rules in the same sweep already see it. Same least
  -- fixpoint as BFS, far smaller intermediate BDDs.
  let sweep reach = foldM (\acc r -> imgRule c0 r acc >>= bor m acc) reach rules
      chain reach k = do
        reach' <- sweep reach
        if reach' == reach then return (reach, k) else chain reach' (k + 1)
  (reach, depth) <- chain initB (1 :: Int)
  fairC <- forM (mFair model) $ \f -> case f of
    FairRules _ is -> do en <- borAll m [ reEn (rulesArr ! i) | i <- is ]; return (FRules is en)
    Justice _ e -> do
      t <- evalMap m varMaps dead e >>= truth m
      return (FJust t)
  let c1 = c0 { cReach = reach, cDepth = depth, cFairC = if useFair then fairC else [] }
  fairS <- if null (cFairC c1) then return reach else egFair c1 reach
  return c1 { cFair = fairS }

-- images ------------------------------------------------------------------------

preRule :: Checker -> RuleEnc -> BDD -> IO BDD
preRule c r s = do
  let m = cMgr c
      md = reMod r
  s' <- rename m (\v -> if IS.member v md then v + 1 else v) s
  andExists m (reRel r) s' (reCubeNext r)

imgRule :: Checker -> RuleEnc -> BDD -> IO BDD
imgRule c r s = do
  let m = cMgr c
  t <- andExists m s (reRel r) (reCubeCur r)
  rename m (\v -> if odd v then v - 1 else v) t

preAll :: Checker -> BDD -> IO BDD
preAll c s = do
  let m = cMgr c
  ps <- mapM (\r -> preRule c r s) (elems (cRules c))
  d <- band m (cDead c) s
  borAll m (d : ps)

imageAll :: Checker -> BDD -> IO BDD
imageAll c s = do
  let m = cMgr c
  ps <- mapM (\r -> imgRule c r s) (elems (cRules c))
  d <- band m (cDead c) s
  borAll m (d : ps)

fixpoint :: (BDD -> IO BDD) -> BDD -> IO BDD
fixpoint f z = do z' <- f z; if z' == z then return z else fixpoint f z'

-- E[g U h] with no fairness adjustment, by backward chaining over the rules
-- (deadlock self-loops add nothing to a least fixpoint)
euPlain :: Checker -> BDD -> BDD -> IO BDD
euPlain c g h = do
  let m = cMgr c
  g' <- band m g (cReach c)
  h' <- band m h (cReach c)
  let sweep z = foldM (\acc r -> preRule c r acc >>= band m g' >>= bor m acc) z (elems (cRules c))
      go z = do z' <- sweep z; if z' == z then return z else go z'
  go h'

egPlain :: Checker -> BDD -> IO BDD
egPlain c g = do
  let m = cMgr c
  g' <- band m g (cReach c)
  fixpoint (\z -> preAll c z >>= band m z) g'

-- | Fair EG (Emerson-Lei generalised to edge-based weak fairness):
--   nu Z. g /\ AND_k EX E[g U target_k(Z)]
--   target_k(Z) = (Z /\ not enabled_k) \/ (g /\ EX_{rules k} Z)   (weak fairness)
--   target_k(Z) = Z /\ J_k                                    (justice)
egFair :: Checker -> BDD -> IO BDD
egFair c g
  | null (cFairC c) = egPlain c g
  | otherwise = do
      let m = cMgr c
      g' <- band m g (cReach c)
      let step z = do
            parts <- forM (cFairC c) $ \fc -> do
              tgt <- targetFor c g' z fc
              eu <- euPlain c g' tgt
              preAll c eu
            band m g' =<< bandAll m parts
      fixpoint step g'

targetFor :: Checker -> BDD -> BDD -> FairEnc -> IO BDD
targetFor c g z fc = do
  let m = cMgr c
  case fc of
    FJust j -> band m z j
    FRules is en -> do
      dis <- bdiff m z en
      pg <- borAll m =<< mapM (\i -> preRule c (cRules c ! i) z) is
      taken <- band m g pg >>= band m z
      bor m dis taken

-- CTL ------------------------------------------------------------------------------

satSet :: Checker -> CTL -> IO BDD
satSet c f = do
  let m = cMgr c
      reach = cReach c
      fair = cFair c
      exF x = do x' <- band m x fair; p <- preAll c x'; band m p reach
      euF g h = do h' <- band m h fair; euPlain c g h'
      notR x = bdiff m reach x
      go f' = case f' of
        CA e -> do t <- evalMap m (cVarMaps c) (cDead c) e >>= truth m; band m t reach
        CNot a -> go a >>= notR
        CAnd a b -> do x <- go a; y <- go b; band m x y
        COr a b -> do x <- go a; y <- go b; bor m x y
        CEX a -> go a >>= exF
        CEF a -> go a >>= euF reach
        CEU a b -> do x <- go a; y <- go b; euF x y
        CEG a -> go a >>= egFair c
        CAX a -> go a >>= notR >>= exF >>= notR
        CAF a -> go a >>= notR >>= egFair c >>= notR
        CAG a -> go a >>= notR >>= euF reach >>= notR
        CAU a b -> do
          x <- go a; y <- go b
          nx <- notR x; ny <- notR y
          nxy <- band m nx ny
          u <- euF ny nxy
          eg <- egFair c ny
          bor m u eg >>= notR
  go f

-- states -------------------------------------------------------------------------

pickState :: Checker -> BDD -> IO (Maybe State)
pickState c s = fmap decodeAll <$> pickPath (cMgr c) s
  where
    decodeAll path =
      let asg = IM.fromList path
          bit b = if IM.findWithDefault False b asg then 1 else 0
      in [ vLo v + foldl (\acc b -> 2 * acc + bit b) 0 (cBits c ! i) | (i, v) <- assocs (cVars c) ]

stateBDD :: Checker -> State -> IO BDD
stateBDD c st = do
  let m = cMgr c
  parts <- forM (zip [0 ..] st) $ \(i, x) ->
    return (fromMaybe 0 (lookup x (cVarMaps c ! i)))
  bandAll m parts

stateSetToList :: Checker -> BDD -> IO [State]
stateSetToList c s0 = go s0 []
  where
    go s acc
      | s == 0 = return (reverse acc)
      | otherwise = do
          Just st <- pickState c s
          b <- stateBDD c st
          s' <- bdiff (cMgr c) s b
          go s' (st : acc)

reachSet, initSet :: Checker -> BDD
reachSet = cReach
initSet = cInit

setSize :: Checker -> BDD -> IO Integer
setSize c = satCount (cMgr c) (cCurVars c)

-- the label of a transition s -> t
stepLabel :: Checker -> BDD -> BDD -> IO String
stepLabel c sB tB = do
  let m = cMgr c
      try' [] = do
        d <- band m (cDead c) sB
        return (if d /= 0 && sB == tB then "(deadlock: stutter)" else "?")
      try' (r : rs) = do
        x <- imgRule c r sB >>= band m tB
        if x /= 0 then return (reName r) else try' rs
  try' (elems (cRules c))

-- | Shortest path (by BFS layers) from some state of @s0@ to some state of
-- @tgt@, only leaving states inside @w@.
pathFrom :: Checker -> BDD -> BDD -> BDD -> Bool -> IO (Maybe (State, [(String, State)]))
pathFrom c w s0 tgt minOne = do
  let m = cMgr c
  hit0 <- band m s0 tgt
  if not minOne && hit0 /= 0
    then do Just s <- pickState c hit0; return (Just (s, []))
    else do
      let loop rings seen = do
            fr <- band m (head rings) w
            nxt <- imageAll c fr >>= band m (cReach c)
            hit <- band m nxt tgt
            if hit /= 0 then Just <$> back rings hit else do
              new <- bdiff m nxt seen
              if new == 0 then return Nothing else do
                seen' <- bor m seen new
                loop (new : rings) seen'
          back rings hit = do
            Just t <- pickState c hit
            tB <- stateBDD c t
            let walk [] tSt _ acc = return (tSt, acc)
                walk (ring : rest) tSt tb acc = do
                  cand <- preAll c tb >>= band m ring >>= band m w
                  Just p <- pickState c cand
                  pB <- stateBDD c p
                  lbl <- stepLabel c pB tb
                  walk rest p pB ((lbl, tSt) : acc)
            walk rings t tB []
      loop [s0] s0

-- | A fair lasso inside z (= EG_fair g) starting at state s.
lasso :: Checker -> BDD -> BDD -> State -> IO ([(String, State)], Int)
lasso c g z s = go s []
  where
    m = cMgr c
    go cur stem = do
      curB <- stateBDD c cur
      let constraint (pos, seg) fc = do
            posB <- stateBDD c pos
            case fc of
              FJust j -> do
                t <- band m z j
                Just (_, p) <- pathFrom c z posB t False
                return (lastOr pos p, seg ++ p)
              FRules is en -> do
                dis <- bdiff m z en
                pg <- borAll m =<< mapM (\i -> preRule c (cRules c ! i) z) is
                taken <- band m g pg >>= band m z
                t <- bor m dis taken
                Just (_, p) <- pathFrom c z posB t False
                let e = lastOr pos p
                eB <- stateBDD c e
                isDis <- band m eB dis
                if isDis /= 0 then return (e, seg ++ p) else do
                  let pickRule [] = error "lasso: fairness step not found"
                      pickRule (i : rest) = do
                        let r = cRules c ! i
                        nx <- imgRule c r eB >>= band m z
                        if nx == 0 then pickRule rest else do
                          Just t' <- pickState c nx
                          return (e, seg ++ p ++ [(reName r, t')])
                  (e', seg') <- pickRule is
                  return (lastOr e' seg', seg')
      (pos, seg0) <- foldM constraint (cur, []) (cFairC c)
      seg <- if not (null seg0) then return seg0 else do
        Just (_, p) <- pathFrom c z curB z True
        return (take 1 p)
      let pos' = lastOr pos seg
      pB <- stateBDD c pos'
      back <- if pos' == cur then return (Just (cur, [])) else pathFrom c z pB curB False
      case back of
        Just (_, p) -> return (stem ++ seg ++ p, length stem)
        Nothing -> go pos' (stem ++ seg)
    lastOr x [] = x
    lastOr _ xs = snd (last xs)

-- | Explain why the states of s satisfy f, as a path (or lasso) from one of them.
explain :: Checker -> CTL -> BDD -> IO Trace
explain c f s = case f of
  _ | not (isTemporal f) -> done
  CAnd a b -> explain c (if isTemporal a then a else b) s
  COr a b -> do
    sa <- satSet c a >>= band m s
    if sa /= 0 then explain c a sa else explain c b s
  CEX g -> do
    Just st <- pickState c s
    stB <- stateBDD c st
    tg <- satSet c g >>= band m (cFair c)
    nx <- imageAll c stB >>= band m tg
    Just t <- pickState c nx
    tB <- stateBDD c t
    lbl <- stepLabel c stB tB
    rest <- explain c g tB
    return (prepend st [(lbl, t)] rest)
  CEF g -> explain c (CEU (CA (Lit 1)) g) s
  CEU g h -> do
    w <- satSet c g
    tg <- satSet c h >>= band m (cFair c)
    Just (st, p) <- pathFrom c w s tg False
    let e = if null p then st else snd (last p)
    eB <- stateBDD c e
    rest <- explain c h eB
    return (prepend st p rest)
  CEG g -> do
    z <- satSet c f
    gs <- satSet c g
    Just st <- pickState c s
    (p, loopAt) <- lasso c gs z st
    return (Trace st p (Just loopAt))
  _ -> done
  where
    m = cMgr c
    done = do Just st <- pickState c s; return (Trace st [] Nothing)
    prepend st p rest = Trace st (p ++ tSteps rest) (fmap (+ length p) (tLoop rest))

isExistential :: CTL -> Bool
isExistential f = case f of
  CEX _ -> True; CEF _ -> True; CEG _ -> True; CEU _ _ -> True
  CAnd a b -> isExistential a || isExistential b
  COr a b -> isExistential a || isExistential b
  _ -> False

checkSpec :: Checker -> CTL -> Bool -> IO Result
checkSpec c f wantTrace = do
  let m = cMgr c
  sf <- satSet c f
  bad <- bdiff m (cInit c) sf
  if bad /= 0
    then do
      tr <- if not wantTrace then return Nothing else do
        let nf = negCTL f
        if isTemporal nf && not (isExistential nf) then return Nothing else do
          t <- explain c nf bad
          return (Just ("counterexample", t))
      return (Result False tr)
    else do
      tr <- if not wantTrace || not (isExistential f) || cInit c == 0 then return Nothing else do
        t <- explain c f (cInit c)
        return (Just ("witness", t))
      return (Result True tr)

checkerStats :: Checker -> IO Stats
checkerStats c = do
  let m = cMgr c
  r <- setSize c (cReach c)
  rn <- nodeCount m (cReach c)
  tn <- sum <$> mapM (nodeCount m . reRel) (elems (cRules c))
  fs <- setSize c (cFair c)
  dl <- band m (cDead c) (cReach c) >>= setSize c
  let bits = length (cCurVars c)
  return (Stats bits r (cDepth c) rn tn fs dl)
