-- | An independent explicit-state CTL checker, used as a test oracle.
--
-- It shares nothing with the symbolic checker except the core model: states
-- are enumerated one by one with the concrete evaluator, successors are
-- computed by firing rules, A-operators are computed directly (no dualities)
-- when there is no fairness, and fair EG is decided with Tarjan's strongly
-- connected components instead of nested fixpoints.
module Explicit
  ( Ex(..), buildExplicit, exSat, exHolds, exFire, exDist, validateTrace, Step
  ) where

import Control.Monad
import Control.Monad.ST
import Data.Array
import Data.Array.ST
import qualified Data.IntSet as IS
import qualified Data.Map.Strict as M
import Data.STRef

import Model

type State = [Int]
type Step = (String, State)

data Ex = Ex
  { xModel :: Model
  , xStates :: Array Int State
  , xIndex :: M.Map State Int
  , xInit :: IS.IntSet
  , xSucc :: Array Int [(Int, Int)]     -- (rule index or -1 for deadlock stutter, target)
  , xPred :: Array Int [Int]
  , xEn :: Array Int IS.IntSet          -- enabled rule indices
  , xDead :: Array Int Bool
  , xUseFair :: Bool
  }

exFire :: Model -> Rule -> State -> Maybe State
exFire md r st
  | evalExpr env False (rGuard r) == 0 = Nothing
  | all ok news = Just [ maybe x id (lookup i news) | (i, x) <- zip [0 ..] st ]
  | otherwise = Nothing
  where
    arr = listArray (0, length st - 1) st :: Array Int Int
    env = (arr !)
    news = [ (i, evalExpr env False e) | (i, e) <- rAssigns r ]
    vs = listArray (0, length (mVars md) - 1) (mVars md) :: Array Int VarInfo
    ok (i, x) = x >= vLo (vs ! i) && x <= vHi (vs ! i)

buildExplicit :: Bool -> Model -> Ex
buildExplicit useFair md = Ex md statesA index (IS.fromList [ index M.! s | s <- inits ])
                              succA predA enA deadA useFair
  where
    vs = mVars md
    allStates = sequence [ [vLo v .. vHi v] | v <- vs ]
    inits = [ s | s <- allStates, evalExpr (listArray (0, length s - 1) s !) False (mInit md) /= 0 ]
    rules = zip [0 ..] (mRules md)
    succsOf s = [ (i, t) | (i, r) <- rules, Just t <- [exFire md r s] ]
    bfs seen [] acc = (seen, reverse acc)
    bfs seen (s : queue) acc =
      let new = [ t | (_, t) <- succsOf s, not (M.member t seen) ]
          new' = dedup new
          seen' = foldl (\mp t -> M.insert t (M.size mp) mp) seen new'
      in bfs seen' (queue ++ new') (s : acc)
    dedup = M.keys . M.fromList . map (\x -> (x, ()))
    initMap = foldl (\mp t -> if M.member t mp then mp else M.insert t (M.size mp) mp) M.empty inits
    (index, _) = bfs initMap (M.keys initMap `seqOrder` initMap) []
    seqOrder ks mp = map snd (M.toAscList (M.fromList [ (mp M.! k, k) | k <- ks ]))
    n = M.size index
    statesA = array (0, n - 1) [ (i, s) | (s, i) <- M.toList index ]
    succA = listArray (0, n - 1)
      [ if null ss then [(-1, i)] else [ (r, index M.! t) | (r, t) <- ss ]
      | i <- [0 .. n - 1], let ss = succsOf (statesA ! i) ]
    predA = accumArray (flip (:)) [] (0, n - 1) [ (t, s) | s <- [0 .. n - 1], (_, t) <- succA ! s ]
    enA = listArray (0, n - 1) [ IS.fromList [ r | (r, _) <- succA ! i, r >= 0 ] | i <- [0 .. n - 1] ]
    deadA = listArray (0, n - 1) [ IS.null (enA ! i) | i <- [0 .. n - 1] ]

evalAt :: Ex -> Int -> Expr -> Int
evalAt x i e = let s = xStates x ! i
               in evalExpr (listArray (0, length s - 1) s !) (xDead x ! i) e

allIds :: Ex -> IS.IntSet
allIds x = IS.fromList (indices (xStates x))

fairCons :: Ex -> [Fair]
fairCons x = if xUseFair x then mFair (xModel x) else []

-- | Backward closure: states of g that can reach t (t included) through g.
backReach :: Ex -> IS.IntSet -> IS.IntSet -> IS.IntSet
backReach x g t = go t (IS.toList t)
  where
    go seen [] = seen
    go seen (s : rest) =
      let ps = [ p | p <- xPred x ! s, IS.member p g, not (IS.member p seen) ]
          seen' = foldr IS.insert seen ps
      in go seen' (ps ++ rest)

-- | Tarjan's SCCs of the subgraph induced by g.
sccs :: Ex -> IS.IntSet -> [[Int]]
sccs x g = runST $ do
  let n = rangeSize (bounds (xStates x))
  idxA <- newArray (0, n - 1) (-1) :: ST s (STUArray s Int Int)
  lowA <- newArray (0, n - 1) 0 :: ST s (STUArray s Int Int)
  onA <- newArray (0, n - 1) False :: ST s (STUArray s Int Bool)
  counter <- newSTRef 0
  stack <- newSTRef []
  out <- newSTRef []
  let strong v = do
        k <- readSTRef counter; writeSTRef counter (k + 1)
        writeArray idxA v k; writeArray lowA v k
        modifySTRef' stack (v :); writeArray onA v True
        forM_ [ w | (_, w) <- xSucc x ! v, IS.member w g ] $ \w -> do
          iw <- readArray idxA w
          if iw < 0 then do
            strong w
            lw <- readArray lowA w; lv <- readArray lowA v
            writeArray lowA v (min lv lw)
          else do
            on <- readArray onA w
            when on $ do lv <- readArray lowA v; writeArray lowA v (min lv iw)
        lv <- readArray lowA v; iv <- readArray idxA v
        when (lv == iv) $ do
          let pop acc = do
                stk <- readSTRef stack
                let (w, rest) = case stk of
                      (a : b) -> (a, b)
                      [] -> error "tarjan: empty stack"
                writeSTRef stack rest; writeArray onA w False
                if w == v then return (w : acc) else pop (w : acc)
          comp <- pop []
          modifySTRef' out (comp :)
  forM_ (IS.toList g) $ \v -> do
    iv <- readArray idxA v
    when (iv < 0) (strong v)
  readSTRef out

exEG :: Ex -> IS.IntSet -> IS.IntSet
exEG x g = backReach x g good
  where
    good = IS.unions [ IS.fromList c | c <- sccs x g, fairSCC c ]
    fairSCC c =
      let cs = IS.fromList c
          internal = [ (r, s, t) | s <- c, (r, t) <- xSucc x ! s, IS.member t cs ]
          nontrivial = length c > 1 || not (null internal)
          meets (FairRules _ is) =
            any (\s -> IS.null (IS.intersection (xEn x ! s) (IS.fromList is))) c
            || any (\(r, _, _) -> r `elem` is) internal
          meets (Justice _ e) = any (\s -> evalAt x s e /= 0) c
      in nontrivial && all meets (fairCons x)

exSat :: Ex -> CTL -> IS.IntSet
exSat x f0 = go f0
  where
    univ = allIds x
    fair = exEG x univ
    noFair = null (fairCons x)
    comp = IS.difference univ
    exF xs = let t = IS.intersection xs fair
             in IS.fromList [ s | s <- IS.toList univ, any (\(_, u) -> IS.member u t) (xSucc x ! s) ]
    euF g h = backReach x g (IS.intersection h fair)
    axD xs = IS.fromList [ s | s <- IS.toList univ, all (\(_, u) -> IS.member u xs) (xSucc x ! s) ]
    lfpS f z = let z' = f z in if z' == z then z else lfpS f z'
    go f = case f of
      CA e -> IS.filter (\s -> evalAt x s e /= 0) univ
      CNot a -> comp (go a)
      CAnd a b -> IS.intersection (go a) (go b)
      COr a b -> IS.union (go a) (go b)
      CEX a -> exF (go a)
      CEF a -> euF univ (go a)
      CEU a b -> euF (go a) (go b)
      CEG a -> exEG x (go a)
      CAX a | noFair -> axD (go a)
            | otherwise -> comp (exF (comp (go a)))
      CAF a | noFair -> let g = go a in lfpS (\z -> IS.union g (axD z)) g
            | otherwise -> comp (exEG x (comp (go a)))
      CAG a | noFair -> let g = go a in lfpS (\z -> IS.intersection g (axD z)) g
            | otherwise -> comp (euF univ (comp (go a)))
      CAU a b | noFair -> let g = go a; h = go b
                          in lfpS (\z -> IS.union h (IS.intersection g (axD z))) h
              | otherwise ->
                  let na = comp (go a); nb = comp (go b)
                  in comp (IS.union (euF nb (IS.intersection na nb)) (exEG x nb))

exHolds :: Ex -> CTL -> Bool
exHolds x f = xInit x `IS.isSubsetOf` exSat x f

-- | BFS distance from state s to the nearest state of t, moving through w.
exDist :: Ex -> IS.IntSet -> Int -> IS.IntSet -> Maybe Int
exDist x w s t = go 0 (IS.singleton s) (IS.singleton s)
  where
    go d fr seen
      | not (IS.null (IS.intersection fr t)) = Just d
      | IS.null fr = Nothing
      | otherwise =
          let nxt = IS.fromList [ u | v <- IS.toList fr, IS.member v w, (_, u) <- xSucc x ! v ]
              new = IS.difference nxt seen
          in go (d + 1) new (IS.union seen new)

-- | Check that a trace is a real execution; for a lasso, that the loop closes
-- and satisfies every fairness constraint. Returns the failure reason.
validateTrace :: Ex -> State -> [Step] -> Maybe Int -> Maybe String
validateTrace x st0 steps loop = case M.lookup st0 (xIndex x) of
  Nothing -> Just "start state is not reachable"
  Just _ -> checkSteps st0 steps
  where
    md = xModel x
    rulesByName = M.fromList [ (rName r, (i, r)) | (i, r) <- zip [0 :: Int ..] (mRules md) ]
    states = st0 : map snd steps
    checkSteps _ [] = checkLoop
    checkSteps s ((lbl, t) : rest)
      | lbl == "(deadlock: stutter)" =
          let i = xIndex x M.! s in
          if xDead x ! i && s == t then checkSteps t rest else Just "bad stutter step"
      | otherwise = case M.lookup lbl rulesByName of
          Nothing -> Just ("unknown rule " ++ lbl)
          Just (_, r) -> if exFire md r s == Just t then checkSteps t rest
                         else Just ("rule " ++ lbl ++ " does not produce the next state")
    checkLoop = case loop of
      Nothing -> Nothing
      Just j
        | j < 0 || j >= length states - 1 -> Just "bad loop index"
        | states !! j /= last states -> Just "loop does not close"
        | otherwise ->
            let cyc = drop j states
                cycSteps = drop j steps
                ids = map (xIndex x M.!) (init cyc)
                ok (FairRules _ is) =
                  any (\i -> IS.null (IS.intersection (xEn x ! i) (IS.fromList is))) ids
                  || any (\(lbl, _) -> lbl `elem` [ rName (mRules md !! k) | k <- is ]) cycSteps
                ok (Justice _ e) = any (\i -> evalAt x i e /= 0) ids
            in if all ok (fairCons x) then Nothing else Just "loop is not fair"
