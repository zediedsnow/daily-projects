{-# LANGUAGE BangPatterns #-}
-- | Differential fuzzer.
--
--  1. BDD algebra vs. truth tables (and canonicity: equal functions <=> equal node ids).
--  2. Random models: the symbolic checker vs. the explicit-state oracle, comparing
--     the reachable set and the full satisfying set of every random CTL formula,
--     with and without fairness.
--  3. Every counterexample/witness is replayed against the concrete semantics
--     (legal steps, closed and fair loops), and the path-shaped ones are checked
--     to be as short as possible.
--  4. Printer/parser round trip of every random model.
module Main (main) where

import Control.Monad
import Data.Bits (xor, shiftR, setBit, testBit, clearBit, popCount, (.&.), (.|.))
import Data.IORef
import qualified Data.IntSet as IS
import Data.List (nub, sort)
import qualified Data.Map.Strict as M
import Data.Array (bounds, rangeSize, (!))
import Data.Word
import System.Environment
import System.Exit
import Text.Printf

import BDD
import Explicit
import Model
import Parse
import Symbolic

-- splitmix64 ------------------------------------------------------------------

newtype Rng = Rng (IORef Word64)

next64 :: Rng -> IO Word64
next64 (Rng r) = do
  s <- readIORef r
  let s' = s + 0x9E3779B97F4A7C15
      z1 = (s' `xor` (s' `shiftR` 30)) * 0xBF58476D1CE4E5B9
      z2 = (z1 `xor` (z1 `shiftR` 27)) * 0x94D049BB133111EB
  writeIORef r s'
  return (z2 `xor` (z2 `shiftR` 31))

range :: Rng -> Int -> Int -> IO Int
range g lo hi = do w <- next64 g; return (lo + fromIntegral (w `mod` fromIntegral (hi - lo + 1)))

chance :: Rng -> Int -> IO Bool
chance g pct = (< pct) <$> range g 0 99

pick :: Rng -> [a] -> IO a
pick g xs = (xs !!) <$> range g 0 (length xs - 1)

-- 1. BDD algebra ---------------------------------------------------------------

data F = FV Int | FT | FF | FN F | FA F F | FO F F | FX F F deriving Show

genF :: Rng -> Int -> Int -> IO F
genF g n d = do
  k <- range g 0 (if d <= 0 then 1 else 6)
  case k of
    0 -> FV <$> range g 0 (n - 1)
    1 -> pick g [FT, FF, FV 0]
    2 -> FN <$> genF g n (d - 1)
    3 -> FA <$> genF g n (d - 1) <*> genF g n (d - 1)
    4 -> FO <$> genF g n (d - 1) <*> genF g n (d - 1)
    5 -> FX <$> genF g n (d - 1) <*> genF g n (d - 1)
    _ -> FV <$> range g 0 (n - 1)

-- truth tables as Integer bitsets over 2^n assignments
ttVar :: Int -> Int -> Integer
ttVar n v = foldl setBit 0 [ a | a <- [0 .. 2 ^ n - 1], testBit a v ]

ttAll :: Int -> Integer
ttAll n = 2 ^ (2 ^ n :: Int) - 1

tt :: Int -> F -> Integer
tt n f = case f of
  FV v -> ttVar n v
  FT -> ttAll n
  FF -> 0
  FN a -> ttAll n `xor` tt n a
  FA a b -> tt n a .&. tt n b
  FO a b -> tt n a .|. tt n b
  FX a b -> tt n a `xor` tt n b

build :: Manager -> F -> IO BDD
build m f = case f of
  FV v -> var m v
  FT -> return bddTrue
  FF -> return bddFalse
  FN a -> build m a >>= bnot m
  FA a b -> do x <- build m a; y <- build m b; band m x y
  FO a b -> do x <- build m a; y <- build m b; bor m x y
  FX a b -> do x <- build m a; y <- build m b; bxor m x y

ttOf :: Manager -> Int -> BDD -> IO Integer
ttOf m n b = foldM (\acc a -> do
                     v <- evalBDD m (testBit a) b
                     return (if v then setBit acc a else acc)) 0 [0 .. 2 ^ n - 1]

ttExists :: Int -> [Int] -> Integer -> Integer
ttExists n vs t = foldl step t vs
  where step acc v = let lo = foldl setBit 0 [ a | a <- [0 .. 2 ^ n - 1], testBit acc (clearBit a v) ]
                         hi = foldl setBit 0 [ a | a <- [0 .. 2 ^ n - 1], testBit acc (setBit a v) ]
                     in lo .|. hi

bddFuzz :: Rng -> Int -> IO (Int, Int)
bddFuzz g iters = do
  checks <- newIORef (0 :: Int)
  bad <- newIORef (0 :: Int)
  let check what ok = do
        modifyIORef' checks (+ 1)
        unless ok $ do
          modifyIORef' bad (+ 1)
          b <- readIORef bad
          when (b <= 5) (putStrLn ("  BDD MISMATCH: " ++ what))
  forM_ [1 .. iters] $ \_ -> do
    m <- newManagerSized 12 10
    n <- range g 1 9
    fs <- replicateM 4 (genF g n 5)
    bs <- mapM (build m) fs
    let ts = map (tt n) fs
    -- each built BDD has the right truth table and model count
    forM_ (zip bs ts) $ \(b, t) -> do
      t' <- ttOf m n b
      check "truth table" (t == t')
      c <- satCount m [0 .. n - 1] b
      check "satCount" (c == toInteger (popCount t))
    -- canonicity on every pair
    forM_ [ (i, j) | i <- [0 .. 3], j <- [0 .. 3], i < j ] $ \(i, j) ->
      check "canonicity" ((bs !! i == bs !! j) == (ts !! i == ts !! j))
    let [b0, b1, b2, b3] = bs; [t0, t1, t2, _] = ts
    -- ite, implication, difference
    r <- ite m b0 b1 b2
    tr <- ttOf m n r
    check "ite" (tr == ((t0 .&. t1) .|. ((ttAll n `xor` t0) .&. t2)))
    -- quantification and relational product over a random cube
    k <- range g 0 n
    qs <- nub <$> replicateM k (range g 0 (n - 1))
    cq <- cube m qs
    e <- exists m b0 cq
    te <- ttOf m n e
    check "exists" (te == ttExists n qs t0)
    a <- forAll m b0 cq
    ta <- ttOf m n a
    check "forall" (ta == (ttAll n `xor` ttExists n qs (ttAll n `xor` t0)))
    ae <- andExists m b0 b1 cq
    tae <- ttOf m n ae
    check "andExists" (tae == ttExists n qs (t0 .&. t1))
    -- an order-preserving rename: v -> 2v (+1 for odd selection)
    let sub v = 2 * v + (if odd (v * 7 + n) then 1 else 0)
    rn <- rename m sub b3
    okR <- and <$> forM [0 .. 2 ^ n - 1 :: Int] (\asg -> do
      x <- evalBDD m (testBit asg) b3
      y <- evalBDD m (\v -> testBit asg (v `div` 2)) rn
      return (x == y))
    check "rename" okR
    -- picked path satisfies
    mp <- pickPath m b1
    case mp of
      Nothing -> check "pickPath on false" (t1 == 0)
      Just p -> do
        let asg = foldl (\acc (v, x) -> if x then setBit acc v else acc) (0 :: Int) p
        v <- evalBDD m (testBit asg) b1
        check "pickPath" v
  (,) <$> readIORef checks <*> readIORef bad

-- 2. random models --------------------------------------------------------------

genInt :: Rng -> [VarInfo] -> Int -> IO Expr
genInt g vs d = do
  k <- range g 0 (if d <= 0 then 1 else 7)
  case k of
    0 -> Lit <$> range g (-2) 4
    1 -> V <$> range g 0 (length vs - 1)
    2 -> V <$> range g 0 (length vs - 1)
    3 -> Bin <$> pick g [Add, Sub, Add, Mul] <*> genInt g vs (d - 1) <*> genInt g vs (d - 1)
    4 -> Bin <$> pick g [Div, Mod] <*> genInt g vs (d - 1) <*> genInt g vs (d - 1)
    5 -> Neg <$> genInt g vs (d - 1)
    6 -> Ite <$> genBool g vs (d - 1) <*> genInt g vs (d - 1) <*> genInt g vs (d - 1)
    _ -> do i <- range g 0 (length vs - 1); c <- range g (-1) 1; return (Bin Add (V i) (Lit c))

genBool :: Rng -> [VarInfo] -> Int -> IO Expr
genBool g vs d = do
  k <- range g 0 (if d <= 0 then 1 else 6)
  case k of
    0 -> do i <- range g 0 (length vs - 1)
            let v = vs !! i
            c <- range g (vLo v) (vHi v)
            op <- pick g [Eq, Eq, Ne, Lt, Ge]
            return (Bin op (V i) (Lit c))
    1 -> V <$> range g 0 (length vs - 1)
    2 -> Bin <$> pick g [Eq, Ne, Lt, Le, Gt, Ge] <*> genInt g vs (d - 1) <*> genInt g vs (d - 1)
    3 -> Bin <$> pick g [And, Or, And, Or, Imp, Iff] <*> genBool g vs (d - 1) <*> genBool g vs (d - 1)
    4 -> Not <$> genBool g vs (d - 1)
    5 -> Bin <$> pick g [And, Or] <*> genBool g vs (d - 1) <*> genBool g vs (d - 1)
    _ -> Lit <$> pick g [0, 1]

genCTL :: Rng -> [VarInfo] -> Int -> IO CTL
genCTL g vs d = do
  k <- range g 0 (if d <= 0 then 0 else 13)
  let sub = genCTL g vs (d - 1)
  case k of
    0 -> do dl <- chance g 8
            if dl then return (CA Deadlock) else CA <$> genBool g vs 2
    1 -> CNot <$> sub
    2 -> CAnd <$> sub <*> sub
    3 -> COr <$> sub <*> sub
    4 -> CEX <$> sub
    5 -> CEF <$> sub
    6 -> CEG <$> sub
    7 -> CEU <$> sub <*> sub
    8 -> CAX <$> sub
    9 -> CAF <$> sub
    10 -> CAG <$> sub
    11 -> CAU <$> sub <*> sub
    12 -> CEG <$> sub
    _ -> CAF <$> sub

genModel :: Rng -> IO Model
genModel g = do
  big <- chance g 30
  nv <- if big then range g 4 6 else range g 1 4
  vs <- forM [0 .. nv - 1] $ \i -> do
    kind <- if big then range g 0 1 >>= \b -> return (if b == 0 then 0 else 2) else range g 0 2
    case kind of
      0 -> return (VarInfo ("x" ++ show i) 0 1 KBool)
      1 -> do lo <- range g (-2) 1; sz <- range g 1 5
              return (VarInfo ("x" ++ show i) lo (lo + sz - 1) KInt)
      _ -> do sz <- range g 2 4
              return (VarInfo ("x" ++ show i) 0 (sz - 1) (KEnum (take sz ["ea", "eb", "ec", "ed"])))
  allInit <- chance g 25
  ini <- if allInit then return (Lit 1) else genBool g vs 2
  nr <- if big then range g 3 8 else range g 1 5
  rules <- forM [0 .. nr - 1] $ \k -> do
    trueG <- chance g 20
    gd <- if trueG then return (Lit 1) else genBool g vs 2
    na <- range g 0 (min 2 nv)
    targets <- take na . nub <$> replicateM 4 (range g 0 (nv - 1))
    as <- forM targets $ \i -> do e <- genInt g vs 2; return (i, e)
    return (Rule ("r" ++ show k) ("r" ++ show k) gd as)
  nf <- range g 0 3
  fairs <- forM [1 .. nf] $ \_ -> do
    j <- chance g 35
    if j then Justice "j" <$> genBool g vs 2 else do
      grp <- chance g 30
      is <- if grp then sort . nub <$> replicateM 2 (range g 0 (nr - 1)) else (: []) <$> range g 0 (nr - 1)
      return (FairRules "f" is)
  specs <- forM [1 :: Int .. 3] $ \k -> Spec ("s" ++ show k) "" <$> genCTL g vs 3
  return (Model vs ini rules fairs specs)

-- normalise: constant folding and non-temporal Boolean structure into atoms,
-- mirroring what the parser's elaborator does
normCTL :: CTL -> CTL
normCTL f = case f of
  CA e -> CA (foldExpr e)
  CNot a -> case normCTL a of CA e -> CA (foldExpr (Not e)); a' -> CNot a'
  CAnd a b -> case (normCTL a, normCTL b) of
    (CA x, CA y) -> CA (foldExpr (Bin And x y)); (x, y) -> CAnd x y
  COr a b -> case (normCTL a, normCTL b) of
    (CA x, CA y) -> CA (foldExpr (Bin Or x y)); (x, y) -> COr x y
  CEX a -> CEX (normCTL a); CEF a -> CEF (normCTL a); CEG a -> CEG (normCTL a)
  CAX a -> CAX (normCTL a); CAF a -> CAF (normCTL a); CAG a -> CAG (normCTL a)
  CEU a b -> CEU (normCTL a) (normCTL b)
  CAU a b -> CAU (normCTL a) (normCTL b)

normModel :: Model -> Model
normModel md = md
  { mInit = foldExpr (mInit md)
  , mRules = [ r { rGuard = foldExpr (rGuard r), rAssigns = [ (i, foldExpr e) | (i, e) <- rAssigns r ] }
             | r <- mRules md ]
  , mFair = [ case f of FairRules _ is -> FairRules "" is; Justice _ e -> Justice "" (foldExpr e)
            | f <- mFair md ]
  , mSpecs = [ Spec "" "" (normCTL (sFormula s)) | s <- mSpecs md ]
  }

-- 3. driver ----------------------------------------------------------------------

data Counters = Counters
  { cModels :: !Int, cStates :: !Int, cReachOk :: !Int, cFormulas :: !Int, cFormulaBad :: !Int
  , cTraces :: !Int, cTraceBad :: !Int, cShortest :: !Int, cShortBad :: !Int
  , cRoundTrip :: !Int, cRoundBad :: !Int, cFairModels :: !Int, cLassos :: !Int }

main :: IO ()
main = do
  args <- getArgs
  let (nModels, seed, nBdd) = case args of
        [a, b, c] -> (read a, read b, read c)
        [a, b] -> (read a, read b, 3000)
        [a] -> (read a, 1, 3000)
        _ -> (2000, 1, 3000)
  g <- Rng <$> newIORef (fromIntegral (seed :: Int))
  printf "warden differential fuzzer: %d models, %d BDD rounds, seed %d\n" (nModels :: Int) (nBdd :: Int) seed
  (bc, bb) <- bddFuzz g nBdd
  printf "  BDD algebra vs truth tables: %d checks, %d mismatches\n" bc bb
  cnt <- newIORef (Counters 0 0 0 0 0 0 0 0 0 0 0 0 0)
  shown <- newIORef (0 :: Int)
  let bump f = modifyIORef' cnt f
      report md what = do
        k <- readIORef shown
        when (k < 4) $ do
          writeIORef shown (k + 1)
          putStrLn ("  MISMATCH: " ++ what)
          putStr (unlines (map ("    | " ++) (lines (printModel md))))
  forM_ [1 .. nModels] $ \_ -> do
    md <- genModel g
    -- parser round trip
    let txt = printModel md
    case parseModel "<fuzz>" txt of
      Left err -> do bump (\c -> c { cRoundTrip = cRoundTrip c + 1, cRoundBad = cRoundBad c + 1 })
                     report md ("round trip parse error: " ++ err)
      Right md' -> do
        let ok = normModel md' == normModel md
        bump (\c -> c { cRoundTrip = cRoundTrip c + 1, cRoundBad = cRoundBad c + if ok then 0 else 1 })
        unless ok (report md "round trip changed the model")
    forM_ [False, True] $ \useFair -> when (useFair <= not (null (mFair md))) $ do
      let ex = buildExplicit useFair md
          nStates = rangeSize (bounds (xStates ex))
      m <- newManagerSized 12 12
      c <- newChecker m useFair md
      bump (\k -> k { cModels = cModels k + 1, cStates = cStates k + nStates
                    , cFairModels = cFairModels k + (if useFair then 1 else 0) })
      reachL <- stateSetToList c (reachSet c)
      let exSet ids = M.fromList [ (xStates ex ! i, ()) | i <- IS.toList ids ]
          exAll = exSet (IS.fromList [0 .. nStates - 1])
      if M.fromList [ (s, ()) | s <- reachL ] == exAll
        then bump (\k -> k { cReachOk = cReachOk k + 1 })
        else report md ("reachable sets differ (fair=" ++ show useFair ++ ")")
      atoms <- replicateM 2 (genBool g (mVars md) 2)
      let [p, q] = map CA atoms
          shaped = [CAG p, CAF p, CEF p, CEG p, CAU p q, CEU p q, CAG (CEF p), CAG (COr (CNot p) (CAF q))]
          formulas = map sFormula (mSpecs md) ++ shaped
      forM_ formulas $ \f -> do
        -- full satisfying sets agree
        sb <- satSet c f
        sl <- stateSetToList c sb
        let ok = M.fromList [ (s, ()) | s <- sl ] == exSet (exSat ex f)
        bump (\k -> k { cFormulas = cFormulas k + 1, cFormulaBad = cFormulaBad k + if ok then 0 else 1 })
        unless ok (report md ("sat set differs for " ++ showCTL (mVars md) f ++ " (fair=" ++ show useFair ++ ")"))
        -- traces
        r <- checkSpec c f True
        when (resHolds r /= exHolds ex f) $
          report md ("verdict differs for " ++ showCTL (mVars md) f)
        forM_ (resTrace r) $ \(kind, tr) -> do
          let verr = validateTrace ex (tStart tr) (tSteps tr) (tLoop tr)
              states = tStart tr : map snd (tSteps tr)
              startId = xIndex ex M.! tStart tr
              startOk = IS.member startId (xInit ex)
                        && (kind == "witness") == IS.member startId (exSat ex f)
              lastId = xIndex ex M.! last states
              len = length (tSteps tr)
              allId = IS.fromList [0 .. nStates - 1]
              fairE = exSat ex (CEG (CA (Lit 1)))
              -- shape-specific checks: (claim holds, optional expected shortest length)
              (shapeOk, shortest) = case f of
                CAG a | kind == "counterexample" && not (isTemporal a) ->
                  let bad = IS.difference allId (exSat ex a)
                  in (IS.member lastId bad && tLoop tr == Nothing
                     , exDist ex allId startId (IS.intersection bad fairE))
                CEF a | kind == "witness" && not (isTemporal a) ->
                  let good = IS.intersection (exSat ex a) fairE
                  in (IS.member lastId good, exDist ex allId startId good)
                CAF a | kind == "counterexample" ->
                  (tLoop tr /= Nothing && all (\s -> not (IS.member (xIndex ex M.! s) (exSat ex a))) states, Nothing)
                CEG a | kind == "witness" ->
                  (tLoop tr /= Nothing && all (\s -> IS.member (xIndex ex M.! s) (exSat ex a)) states, Nothing)
                _ -> (True, Nothing)
              lenOk = maybe True (== len) shortest
              good = verr == Nothing && startOk && shapeOk && lenOk
          bump (\k -> k { cTraces = cTraces k + 1, cTraceBad = cTraceBad k + if good then 0 else 1
                        , cLassos = cLassos k + maybe 0 (const 1) (tLoop tr)
                        , cShortest = cShortest k + maybe 0 (const 1) shortest
                        , cShortBad = cShortBad k + if lenOk then 0 else 1 })
          unless good $ report md ("bad " ++ kind ++ " for " ++ showCTL (mVars md) f ++ ": "
                                   ++ maybe "" id verr ++ (if startOk then "" else " start")
                                   ++ (if shapeOk then "" else " shape") ++ (if lenOk then "" else " length"))
  k <- readIORef cnt
  printf "  models checked: %d (%d of them with fairness), %d reachable states in total\n"
    (cModels k) (cFairModels k) (cStates k)
  printf "  reachable sets equal: %d/%d\n" (cReachOk k) (cModels k)
  printf "  CTL satisfying sets equal: %d/%d formulas\n" (cFormulas k - cFormulaBad k) (cFormulas k)
  printf "  traces replayed: %d (%d lassos), %d invalid; %d shortest-length checks, %d too long\n"
    (cTraces k) (cLassos k) (cTraceBad k) (cShortest k) (cShortBad k)
  printf "  parser round trips: %d/%d\n" (cRoundTrip k - cRoundBad k) (cRoundTrip k)
  let failures = bb + (cModels k - cReachOk k) + cFormulaBad k + cTraceBad k + cRoundBad k
  if failures == 0 then putStrLn "  ALL CHECKS PASSED" else do
    printf "  %d FAILURES\n" failures
    exitFailure
