{-# LANGUAGE BangPatterns #-}
-- | Reduced ordered binary decision diagrams, from scratch.
--
-- Nodes live in growable unboxed arrays; a node is a triple (var, lo, hi).
-- Node 0 is FALSE and node 1 is TRUE. Hash-consing through an open-addressing
-- unique table makes the representation canonical: two BDDs denote the same
-- Boolean function iff they are the same Int. All operations go through a
-- direct-mapped computed table (a lossy memo cache), which keeps apply,
-- quantification and relational products polynomial in the node counts.
--
-- There is no garbage collection: a model-checking run allocates monotonically
-- and the manager is dropped at the end.
module BDD
  ( Manager, BDD
  , newManager, newManagerSized
  , bddFalse, bddTrue
  , var, nvar, bnot, band, bor, bxor, biff, bimp, bdiff, ite
  , bandAll, borAll
  , cube, exists, forAll, andExists, rename
  , satCount, pickPath, evalBDD
  , nodeCount, totalNodes
  , topVar, lowOf, highOf
  ) where

import Control.Monad
import Data.Array.Base (unsafeRead, unsafeWrite)
import Data.Array.IO
import Data.Bits
import Data.IORef
import qualified Data.IntMap.Strict as IM
import qualified Data.IntSet as IS

type BDD = Int

data Manager = Manager
  { mVars   :: !(IORef (IOUArray Int Int))
  , mLo     :: !(IORef (IOUArray Int Int))
  , mHi     :: !(IORef (IOUArray Int Int))
  , mSize   :: !(IORef Int)               -- nodes allocated
  , mCap    :: !(IORef Int)
  , mUniq   :: !(IORef (IOUArray Int Int)) -- open addressing, -1 = empty
  , mUMask  :: !(IORef Int)
  , mCache  :: !(IOUArray Int Int)          -- 5 ints / entry: op a b c result
  , mCMask  :: !Int
  , mOpSeq  :: !(IORef Int)                 -- fresh op ids for rename calls
  }

terminalVar :: Int
terminalVar = maxBound `div` 2

bddFalse, bddTrue :: BDD
bddFalse = 0
bddTrue = 1

newManager :: IO Manager
newManager = newManagerSized 20 18

-- | @newManagerSized cacheBits nodeBits@
newManagerSized :: Int -> Int -> IO Manager
newManagerSized cbits nbits = do
  let cap = 1 `shiftL` nbits
  vs <- newArray (0, cap - 1) terminalVar
  lo <- newArray (0, cap - 1) 0
  hi <- newArray (0, cap - 1) 0
  writeArray lo 1 1; writeArray hi 1 1
  let usz = 2 * cap
  u <- newArray (0, usz - 1) (-1)
  let csz = 1 `shiftL` cbits
  c <- newArray (0, 5 * csz - 1) (-1)
  Manager <$> newIORef vs <*> newIORef lo <*> newIORef hi <*> newIORef 2
          <*> newIORef cap <*> newIORef u <*> newIORef (usz - 1)
          <*> pure c <*> pure (csz - 1) <*> newIORef 1000

{-# INLINE topVar #-}
topVar :: Manager -> BDD -> IO Int
topVar m n = do a <- readIORef (mVars m); unsafeRead a n

{-# INLINE lowOf #-}
lowOf :: Manager -> BDD -> IO BDD
lowOf m n = do a <- readIORef (mLo m); unsafeRead a n

{-# INLINE highOf #-}
highOf :: Manager -> BDD -> IO BDD
highOf m n = do a <- readIORef (mHi m); unsafeRead a n

totalNodes :: Manager -> IO Int
totalNodes m = readIORef (mSize m)

{-# INLINE hash3 #-}
hash3 :: Int -> Int -> Int -> Int
hash3 a b c =
  let h1 = a * 0x9E3779B1 + b
      h2 = h1 * 0x85EBCA77 + c
      h3 = h2 `xor` (h2 `shiftR` 29)
  in h3 * 0xC2B2AE3D `xor` (h3 `shiftR` 32)

-- | The unique-table constructor: the only way nodes come into existence.
mk :: Manager -> Int -> BDD -> BDD -> IO BDD
mk m !v !l !h
  | l == h = return l
  | otherwise = do
      u <- readIORef (mUniq m)
      mask <- readIORef (mUMask m)
      vs <- readIORef (mVars m); los <- readIORef (mLo m); his <- readIORef (mHi m)
      let probe !i = do
            n <- unsafeRead u i
            if n < 0 then insertAt i
            else do
              nv <- unsafeRead vs n
              if nv /= v then probe ((i + 1) .&. mask) else do
                nl <- unsafeRead los n
                if nl /= l then probe ((i + 1) .&. mask) else do
                  nh <- unsafeRead his n
                  if nh /= h then probe ((i + 1) .&. mask) else return n
          insertAt i = do
            n <- readIORef (mSize m)
            cap <- readIORef (mCap m)
            when (n >= cap) (grow m)
            vs' <- readIORef (mVars m); los' <- readIORef (mLo m); his' <- readIORef (mHi m)
            unsafeWrite vs' n v; unsafeWrite los' n l; unsafeWrite his' n h
            writeIORef (mSize m) (n + 1)
            u' <- readIORef (mUniq m)
            mask' <- readIORef (mUMask m)
            if mask' /= mask
              then reinsert m n            -- table was rebuilt by grow
              else unsafeWrite u i n
            return n
      probe (hash3 v l h .&. mask)

grow :: Manager -> IO ()
grow m = do
  cap <- readIORef (mCap m)
  let cap' = 2 * cap
      copy ref = do
        old <- readIORef ref
        new <- newArray (0, cap' - 1) 0
        forM_ [0 .. cap - 1] $ \i -> unsafeRead old i >>= unsafeWrite new i
        writeIORef ref new
  copy (mVars m); copy (mLo m); copy (mHi m)
  writeIORef (mCap m) cap'
  let usz = 2 * cap'
  u <- newArray (0, usz - 1) (-1)
  writeIORef (mUniq m) u
  writeIORef (mUMask m) (usz - 1)
  n <- readIORef (mSize m)
  forM_ [2 .. n - 1] (reinsert m)

reinsert :: Manager -> Int -> IO ()
reinsert m n = do
  u <- readIORef (mUniq m); mask <- readIORef (mUMask m)
  v <- topVar m n; l <- lowOf m n; h <- highOf m n
  let go !i = do
        x <- unsafeRead u i
        if x < 0 then unsafeWrite u i n else go ((i + 1) .&. mask)
  go (hash3 v l h .&. mask)

-- computed table --------------------------------------------------------

{-# INLINE cacheLookup #-}
cacheLookup :: Manager -> Int -> Int -> Int -> Int -> IO Int
cacheLookup m op a b c = do
  let i = 5 * (hash3 (op * 31 + a) b c .&. mCMask m)
      t = mCache m
  o <- unsafeRead t i
  if o /= op then return (-1) else do
    a' <- unsafeRead t (i + 1); b' <- unsafeRead t (i + 2); c' <- unsafeRead t (i + 3)
    if a' == a && b' == b && c' == c then unsafeRead t (i + 4) else return (-1)

{-# INLINE cacheStore #-}
cacheStore :: Manager -> Int -> Int -> Int -> Int -> Int -> IO ()
cacheStore m op a b c r = do
  let i = 5 * (hash3 (op * 31 + a) b c .&. mCMask m)
      t = mCache m
  unsafeWrite t i op; unsafeWrite t (i + 1) a; unsafeWrite t (i + 2) b
  unsafeWrite t (i + 3) c; unsafeWrite t (i + 4) r

memo :: Manager -> Int -> Int -> Int -> Int -> IO Int -> IO Int
memo m op a b c act = do
  r <- cacheLookup m op a b c
  if r >= 0 then return r else do
    r' <- act
    cacheStore m op a b c r'
    return r'

opAnd, opOr, opXor, opNot, opIte, opEx, opAndEx :: Int
opAnd = 1; opOr = 2; opXor = 3; opNot = 4; opIte = 5; opEx = 6; opAndEx = 7

-- basic constructors -------------------------------------------------------

var :: Manager -> Int -> IO BDD
var m v = mk m v 0 1

nvar :: Manager -> Int -> IO BDD
nvar m v = mk m v 1 0

{-# INLINE cofactors #-}
cofactors :: Manager -> Int -> BDD -> IO (BDD, BDD)
cofactors m v f = do
  fv <- topVar m f
  if fv == v then (,) <$> lowOf m f <*> highOf m f else return (f, f)

bnot :: Manager -> BDD -> IO BDD
bnot m = go
  where
    go 0 = return 1
    go 1 = return 0
    go f = memo m opNot f 0 0 $ do
      v <- topVar m f; l <- lowOf m f; h <- highOf m f
      l' <- go l; h' <- go h
      mk m v l' h'

band, bor, bxor :: Manager -> BDD -> BDD -> IO BDD
band m = go
  where
    go a b
      | a == 0 || b == 0 = return 0
      | a == 1 = return b
      | b == 1 = return a
      | a == b = return a
      | a > b = go b a
      | otherwise = memo m opAnd a b 0 $ do
          va <- topVar m a; vb <- topVar m b
          let v = min va vb
          (a0, a1) <- cofactors m v a; (b0, b1) <- cofactors m v b
          l <- go a0 b0; h <- go a1 b1
          mk m v l h

bor m = go
  where
    go a b
      | a == 1 || b == 1 = return 1
      | a == 0 = return b
      | b == 0 = return a
      | a == b = return a
      | a > b = go b a
      | otherwise = memo m opOr a b 0 $ do
          va <- topVar m a; vb <- topVar m b
          let v = min va vb
          (a0, a1) <- cofactors m v a; (b0, b1) <- cofactors m v b
          l <- go a0 b0; h <- go a1 b1
          mk m v l h

bxor m = go
  where
    go a b
      | a == b = return 0
      | a == 0 = return b
      | b == 0 = return a
      | a == 1 = bnot m b
      | b == 1 = bnot m a
      | a > b = go b a
      | otherwise = memo m opXor a b 0 $ do
          va <- topVar m a; vb <- topVar m b
          let v = min va vb
          (a0, a1) <- cofactors m v a; (b0, b1) <- cofactors m v b
          l <- go a0 b0; h <- go a1 b1
          mk m v l h

biff, bimp, bdiff :: Manager -> BDD -> BDD -> IO BDD
biff m a b = bxor m a b >>= bnot m
bimp m a b = bnot m a >>= \na -> bor m na b
bdiff m a b = bnot m b >>= band m a

bandAll, borAll :: Manager -> [BDD] -> IO BDD
bandAll m = foldM (band m) 1
borAll m = foldM (bor m) 0

ite :: Manager -> BDD -> BDD -> BDD -> IO BDD
ite m = go
  where
    go f g h
      | f == 1 = return g
      | f == 0 = return h
      | g == h = return g
      | g == 1 && h == 0 = return f
      | g == 0 && h == 1 = bnot m f
      | otherwise = memo m opIte f g h $ do
          vf <- topVar m f; vg <- topVar m g; vh <- topVar m h
          let v = minimum [vf, vg, vh]
          (f0, f1) <- cofactors m v f; (g0, g1) <- cofactors m v g; (h0, h1) <- cofactors m v h
          l <- go f0 g0 h0; r <- go f1 g1 h1
          mk m v l r

-- quantification ---------------------------------------------------------

-- | Positive cube of the given variables (the conjunction), used to name a
-- set of variables for quantification.
cube :: Manager -> [Int] -> IO BDD
cube m vs = foldM (\acc v -> mk m v 0 acc) 1 (reverse (IS.toAscList (IS.fromList vs)))

exists :: Manager -> BDD -> BDD -> IO BDD
exists m f0 c0 = go f0 c0
  where
    go f c
      | f <= 1 || c == 1 = return f
      | otherwise = do
          vf <- topVar m f; vc <- topVar m c
          if vc < vf then highOf m c >>= go f
          else memo m opEx f c 0 $ do
            l <- lowOf m f; h <- highOf m f
            if vf == vc
              then do c' <- highOf m c
                      l' <- go l c'
                      if l' == 1 then return 1 else go h c' >>= bor m l'
              else do l' <- go l c; h' <- go h c; mk m vf l' h'

forAll :: Manager -> BDD -> BDD -> IO BDD
forAll m f c = bnot m f >>= \nf -> exists m nf c >>= bnot m

-- | Relational product: exists c. (f and g), without building f and g.
andExists :: Manager -> BDD -> BDD -> BDD -> IO BDD
andExists m f0 g0 c0 = go f0 g0 c0
  where
    go f g c
      | f == 0 || g == 0 = return 0
      | c == 1 = band m f g
      | f == 1 = exists m g c
      | g == 1 || f == g = exists m f c
      | f > g = go g f c
      | otherwise = do
          vf <- topVar m f; vg <- topVar m g; vc <- topVar m c
          let v = min vf vg
          if vc < v then highOf m c >>= go f g
          else memo m opAndEx f g c $ do
            (f0', f1) <- cofactors m v f; (g0', g1) <- cofactors m v g
            if vc == v
              then do c' <- highOf m c
                      l <- go f0' g0' c'
                      if l == 1 then return 1 else go f1 g1 c' >>= bor m l
              else do l <- go f0' g0' c; h <- go f1 g1 c; mk m v l h

-- | Rename variables by an order-preserving map (callers guarantee
-- monotonicity, e.g. current <-> next state copies placed side by side).
rename :: Manager -> (Int -> Int) -> BDD -> IO BDD
rename m sub f0 = do
  op <- atomicModifyIORef' (mOpSeq m) (\k -> (k + 1, k))
  let go f
        | f <= 1 = return f
        | otherwise = memo m op f 0 0 $ do
            v <- topVar m f; l <- lowOf m f >>= go; h <- highOf m f >>= go
            mk m (sub v) l h
  go f0

-- inspection -------------------------------------------------------------

-- | Number of satisfying assignments over the given variable list (the BDD
-- must only depend on those variables).
satCount :: Manager -> [Int] -> BDD -> IO Integer
satCount m vars f0 = do
  let vs = IS.toAscList (IS.fromList vars)
      pos = IM.fromList (zip vs [0 :: Int ..])
      n = length vs
      level f | f <= 1 = return n
              | otherwise = do v <- topVar m f
                               case IM.lookup v pos of
                                 Just p -> return p
                                 Nothing -> error ("satCount: BDD depends on variable " ++ show v)
  ref <- newIORef IM.empty
  let go f
        | f == 0 = return 0
        | f == 1 = return 1
        | otherwise = do
            tbl <- readIORef ref
            case IM.lookup f tbl of
              Just r -> return r
              Nothing -> do
                p <- level f; l <- lowOf m f; h <- highOf m f
                pl <- level l; ph <- level h
                cl <- go l; ch <- go h
                let r = cl * 2 ^ (pl - p - 1) + ch * 2 ^ (ph - p - 1)
                modifyIORef' ref (IM.insert f r)
                return r
  p0 <- level f0
  c <- go f0
  return (c * 2 ^ p0)

-- | One path to TRUE as (variable, value) pairs; Nothing for FALSE.
pickPath :: Manager -> BDD -> IO (Maybe [(Int, Bool)])
pickPath _ 0 = return Nothing
pickPath m f0 = Just <$> go f0
  where
    go 1 = return []
    go f = do
      v <- topVar m f; l <- lowOf m f; h <- highOf m f
      if l /= 0 then ((v, False) :) <$> go l else ((v, True) :) <$> go h

evalBDD :: Manager -> (Int -> Bool) -> BDD -> IO Bool
evalBDD m env = go
  where
    go 0 = return False
    go 1 = return True
    go f = do v <- topVar m f
              if env v then highOf m f >>= go else lowOf m f >>= go

-- | Number of internal nodes reachable from the root.
nodeCount :: Manager -> BDD -> IO Int
nodeCount m f0 = do
  ref <- newIORef IS.empty
  let go f = when (f > 1) $ do
        s <- readIORef ref
        unless (IS.member f s) $ do
          writeIORef ref (IS.insert f s)
          lowOf m f >>= go; highOf m f >>= go
  go f0
  IS.size <$> readIORef ref
