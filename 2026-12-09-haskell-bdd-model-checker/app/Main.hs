module Main (main) where

import Control.Monad
import Data.Array (elems)
import qualified Data.Map.Strict as M
import Data.List (intercalate, isPrefixOf)
import GHC.Clock (getMonotonicTime)
import System.Environment (getArgs)
import System.Exit
import System.IO
import Text.Printf (printf)

import BDD (newManager, totalNodes)
import Explicit
import Model
import Parse
import Symbolic

data Opts = Opts { oReach :: Bool, oOrder :: Bool, oFair :: Bool, oFull :: Bool, oVerify :: Bool, oSet :: [(String, Int)], oFiles :: [FilePath] }

usage :: String
usage = unlines
  [ "usage: warden [--no-fair] [--full] [--verify] [--set NAME=VALUE]... MODEL.wd..."
  , "  --set N=8   override a constant declared in the model"
  , "  --reach     only compute the reachable states (skip the specs)"
  , "  --decl-order  BDD variables in declaration order (default interleaves arrays)"
  , "  --no-fair   ignore fair/justice declarations"
  , "  --full      print complete traces (default: elide the middle of long ones)"
  , "  --verify    also run the explicit-state oracle and cross-check every result"
  ]

main :: IO ()
main = do
  hSetBuffering stdout LineBuffering
  args <- getArgs
  let opts = go (Opts False True True False False [] []) args
      go o ("--set" : kv : rest) = case break (== '=') kv of
        (k, '=' : v) | [(n, "")] <- reads v -> go o { oSet = oSet o ++ [(k, n)] } rest
        _ -> error ("bad --set " ++ kv)
      go o (a : rest) = go (opt o a) rest
      go o [] = o
      opt o a = case a of
        "--no-fair" -> o { oFair = False }
        "--decl-order" -> o { oOrder = False }
        "--reach" -> o { oReach = True }
        "--full" -> o { oFull = True }
        "--verify" -> o { oVerify = True }
        _ | "-" `isPrefixOf` a -> o
          | otherwise -> o { oFiles = oFiles o ++ [a] }
  when (null (oFiles opts) || any (`elem` ["-h", "--help"]) args) $ do
    putStr usage; exitSuccess
  oks <- mapM (runFile opts) (oFiles opts)
  unless (and oks) (exitWith (ExitFailure 2))

runFile :: Opts -> FilePath -> IO Bool
runFile opts path = do
  src <- readFile path
  case parseModelWith (M.fromList (oSet opts)) path src of
    Left err -> do hPutStrLn stderr ("error: " ++ err); return False
    Right md -> do
      t0 <- getMonotonicTime
      mgr <- newManager
      c <- newCheckerWith (oOrder opts) mgr (oFair opts) md
      st <- checkerStats c
      t1 <- getMonotonicTime
      let nf = if oFair opts then length (mFair md) else 0
      printf "%s\n" path
      printf "  %d variables, %d state bits, %d rule instances, %d fairness constraint%s\n"
        (length (mVars md)) (stBits st) (length (mRules md)) nf (if nf == 1 then "" else "s")
      printf "  reachable: %s states (fixpoint after %d sweeps), %s deadlocked  (%d BDD nodes, %.2f s)\n"
        (commas (stReachable st)) (stDepth st) (commas (stDeadlocks st)) (stReachNodes st) (t1 - t0)
      when (nf > 0) $ printf "  fair states: %s\n" (commas (stFairStates st))
      let ex = buildExplicit (oFair opts) md
      when (oVerify opts) $ do
        let n = length (elems (xStates ex))
        printf "  explicit oracle: %d reachable states %s\n" n
          (if toInteger n == stReachable st then "(agrees)" else "(DISAGREES)")
      results <- forM (if oReach opts then [] else mSpecs md) $ \sp -> do
        ta <- getMonotonicTime
        r <- checkSpec c (sFormula sp) True
        tb <- getMonotonicTime
        printf "  [%s] %-12s %s   (%.3f s)\n" (if resHolds r then "PASS" else "FAIL")
          (sName sp) (sText sp) (tb - ta)
        forM_ (resTrace r) $ \(kind, tr) -> printTrace opts md kind tr
        ok <- if not (oVerify opts) then return True else do
          let eh = exHolds ex (sFormula sp)
              tv = case resTrace r of
                Nothing -> Nothing
                Just (_, tr) -> validateTrace ex (tStart tr) (tSteps tr) (tLoop tr)
          when (eh /= resHolds r) $ printf "         ORACLE DISAGREES (explicit says %s)\n" (show eh)
          forM_ tv $ \e -> printf "         TRACE INVALID: %s\n" e
          return (eh == resHolds r && tv == Nothing)
        return (resHolds r, ok)
      t2 <- getMonotonicTime
      nodes <- totalNodes mgr
      printf "  %d/%d specs hold; %s BDD nodes allocated; %.2f s total\n\n"
        (length (filter fst results))
        (length (mSpecs md)) (commas (toInteger nodes)) (t2 - t0)
      return (all snd results)

printTrace :: Opts -> Model -> String -> Trace -> IO ()
printTrace opts md kind tr = do
  let states = tStart tr : map snd (tSteps tr)
      labels = "(initial)" : map fst (tSteps tr)
      n = length states
      vs = mVars md
      shape = case tLoop tr of
        Nothing -> show (n - 1) ++ " step" ++ (if n == 2 then "" else "s")
        Just j -> "lasso, " ++ show (n - 1) ++ " steps, loop back to state " ++ show j
      line i prev st lbl = do
        let changed = case prev of
              Nothing -> grouped (zip vs st)
              Just p -> [ vName v ++ "=" ++ showValue v x
                        | (k, (v, x)) <- zip [0 :: Int ..] (zip vs st), p !! k /= x ]
            mark = case tLoop tr of
              Just j | j == i -> " <- loop start"
              _ -> ""
        printf "      %4d  %-18s %s%s\n" i lbl
          (if null changed then "(no change)" else unwords changed) mark
      keep i = oFull opts || n <= 40 || i < 15 || i >= n - 15
  printf "         %s: %s\n" kind shape
  forM_ (zip3 [0 ..] states labels) $ \(i, st, lbl) -> do
    let prev = if i == 0 then Nothing else Just (states !! (i - 1))
    when (keep i) (line i prev st lbl)
    when (not (keep i) && keep (i - 1)) $
      printf "       ...  (%d steps elided, use --full)\n" (n - 30)
  case tLoop tr of
    Just j -> printf "            (state %d = state %d: the loop repeats forever)\n" (n - 1) j
    Nothing -> return ()

-- full state, with arrays shown as name=[a,b,c]
grouped :: [(VarInfo, Int)] -> [String]
grouped [] = []
grouped ((v, x) : rest) = case break (== '[') (vName v) of
  (base, '[' : _) ->
    let (same, others) = span (\(w, _) -> takeWhile (/= '[') (vName w) == base) rest
    in (base ++ "=[" ++ intercalate "," [ showValue w y | (w, y) <- (v, x) : same ] ++ "]") : grouped others
  _ -> (vName v ++ "=" ++ showValue v x) : grouped rest

commas :: Integer -> String
commas k
  | k < 0 = '-' : commas (negate k)
  | otherwise = reverse (intercalate "," (chunks (reverse (show k))))
  where chunks [] = []
        chunks s = take 3 s : chunks (drop 3 s)
