module CompileM
  ( CompileError(..)
  , CompileState(..)
  , CompileM(..)
  , Step(..)
  , runCompileM
  , initialCompileState
  , initialCompileStateForTarget
  , throwC
  , withErrorContext
  , freshTemp
  , freshBlock
  , freshLabel
  , freshDataLabel
  , addDataItem
  , bindVar
  , bindScopedGlobal
  , bindScopedFunction
  , bindStruct
  , bindGlobal
  , bindConstant
  , bindFunction
  , bindFunctionType
  , NameBinding(..)
  , resolveName
  , resolveCallee
  , bindingType
  , isFunctionBinding
  , lookupGlobalType
  , lookupConstant
  , lookupFunction
  , lookupFunctionType
  , lookupStruct
  , lookupStructSizeCache
  , cacheStructSize
  , lookupStructMemberCache
  , cacheStructMember
  , targetWordSize
  , currentFunctionName
  , withCurrentFunction
  , currentReturnType
  , withFunctionScope
  , withVarScope
  , withLoopTargets
  , withSwitch
  , currentSwitchType
  , addSwitchLabel
  , currentBreakTarget
  , currentContinueTarget
  , labelBlock
  ) where

import Base
import LowerBuiltins
import TextUtil
import TypesAst
import TypesIr
import SymbolTable

data CompileError = CompileError String

data CompileState = CompileState
  { csNextTemp :: Int
  , csNextBlock :: Int
  , csNextLabel :: Int
  , csDataPrefix :: String
  , csVars :: SymbolMap NameBinding
  , csStructs :: SymbolMap (AggregateKind, [Field])
  , csStructSizes :: SymbolMap Int
  , csStructMembers :: SymbolMap (SymbolMap (CType, Int))
  , csGlobals :: SymbolMap CType
  , csConstants :: SymbolMap Int
  , csFunctions :: SymbolSet
  , csFunctionTypes :: SymbolMap CType
  , csLabels :: SymbolMap BlockId
  , csDataItems :: [DataItem]
  , csBreakTargets :: [BlockId]
  , csContinueTargets :: [BlockId]
  , csSwitch :: Maybe (CType, [(Maybe ([Instr], Operand), BlockId)])
  , csTargetBits :: Int
  , csCurrentFunction :: Maybe String
  }

-- | Result of one CompileM step. Uses a single constructor instead of
-- the equivalent @Either CompileError (a, CompileState)@: saves the
-- outer @Right@ + the @(,)@ tuple, i.e. ~2 cells per successful bind.
data Step a = StepOk a CompileState | StepErr CompileError

data CompileM a = CompileM
  { unCompileM :: CompileState -> Step a
  }

instance Functor CompileM where
  fmap f action = CompileM $ \st -> case unCompileM action st of
    StepErr err -> StepErr err
    StepOk x st' -> StepOk (f x) st'

instance Applicative CompileM where
  pure x = CompileM $ \st -> StepOk x st
  ff <*> fx = CompileM $ \st -> case unCompileM ff st of
    StepErr err -> StepErr err
    StepOk f st' -> case unCompileM fx st' of
      StepErr err -> StepErr err
      StepOk x st'' -> StepOk (f x) st''

instance Monad CompileM where
  return = pure
  action >>= next = CompileM $ \st -> case unCompileM action st of
    StepErr err -> StepErr err
    StepOk x st' -> unCompileM (next x) st'

-- Convert to Either only at the external compilation boundary.
runCompileM :: CompileM a -> CompileState -> Either CompileError (a, CompileState)
runCompileM action st = case unCompileM action st of
  StepErr err -> Left err
  StepOk x st' -> Right (x, st')

initialCompileState :: CompileState
initialCompileState = CompileState
  { csNextTemp = 0
  , csNextBlock = 0
  , csNextLabel = 0
  , csDataPrefix = "HCC_DATA"
  , csVars = symbolMapEmpty
  , csStructs = symbolMapEmpty
  , csStructSizes = symbolMapEmpty
  , csStructMembers = symbolMapEmpty
  , csGlobals = symbolMapEmpty
  , csConstants = symbolMapEmpty
  , csFunctions = symbolSetEmpty
  , csFunctionTypes = symbolMapEmpty
  , csLabels = symbolMapEmpty
  , csDataItems = []
  , csBreakTargets = []
  , csContinueTargets = []
  , csSwitch = Nothing
  , csTargetBits = 64
  , csCurrentFunction = Nothing
  }

initialCompileStateForTarget :: String -> Int -> CompileState
initialCompileStateForTarget prefix bits =
  initialCompileState { csDataPrefix = prefix, csTargetBits = bits }

throwC :: String -> CompileM a
throwC msg = CompileM $ \_ -> StepErr (CompileError msg)

withErrorContext :: String -> CompileM a -> CompileM a
withErrorContext context action = CompileM $ \st ->
  case unCompileM action st of
    StepErr (CompileError msg) -> StepErr (CompileError (context ++ ": " ++ msg))
    StepOk x st' -> StepOk x st'

getC :: (CompileState -> a) -> CompileM a
getC f = CompileM $ \st -> StepOk (f st) st

modifyC :: (CompileState -> CompileState) -> CompileM ()
modifyC f = CompileM $ \st -> StepOk () (f st)

freshTemp :: CompileM Temp
freshTemp = CompileM $ \st ->
  let n = csNextTemp st
  in StepOk (Temp n) (st { csNextTemp = n + 1 })

freshBlock :: CompileM BlockId
freshBlock = CompileM $ \st ->
  let n = csNextBlock st
  in StepOk (BlockId n) (st { csNextBlock = n + 1 })

freshLabel :: CompileM String
freshLabel = CompileM $ \st ->
  let n = csNextLabel st
  in StepOk ("L" ++ show n) (st { csNextLabel = n + 1 })

freshDataLabel :: CompileM String
freshDataLabel = do
  label <- freshLabel
  prefix <- getC csDataPrefix
  pure (prefix ++ "_" ++ label)

addDataItem :: DataItem -> CompileM ()
-- Callers insert each freshDataLabel exactly once, never replace a definition.
addDataItem item =
  modifyC $ \st -> st { csDataItems = item : csDataItems st }

bindVar :: String -> Temp -> CType -> CompileM ()
bindVar name temp ty =
  modifyC $ \st -> st { csVars = symbolMapInsert name (LocalBinding temp ty) (csVars st) }

bindScopedGlobal :: String -> String -> CType -> CompileM ()
bindScopedGlobal name label ty = do
  rejectReservedSymbol "global" name
  modifyC $ \st -> st { csVars = symbolMapInsert name (GlobalBinding label ty) (csVars st) }

bindScopedFunction :: String -> CType -> CompileM ()
bindScopedFunction name ty = do
  rejectReservedSymbol "function" name
  modifyC $ \st -> st { csVars = symbolMapInsert name (FunctionBinding (Just ty)) (csVars st) }

bindStruct :: String -> AggregateKind -> [Field] -> CompileM ()
bindStruct name kind fields =
  modifyC $ \st -> st
    { csStructs = symbolMapInsert name (kind, fields) (csStructs st)
    , csStructSizes = symbolMapDelete name (csStructSizes st)
    , csStructMembers = symbolMapDelete name (csStructMembers st)
    }

bindGlobal :: String -> CType -> CompileM ()
bindGlobal name ty = do
  rejectReservedSymbol "global" name
  modifyC $ \st -> st { csGlobals = symbolMapInsert name ty (csGlobals st) }

rejectReservedSymbol :: String -> String -> CompileM ()
rejectReservedSymbol kind name =
  when ("FUNCTION_" `prefixOf` name || "HCC_DATA_" `prefixOf` name)
    (throwC (kind ++ " name " ++ show name ++ " uses a reserved HCC label prefix"))

bindConstant :: String -> Int -> CompileM ()
bindConstant name value =
  modifyC $ \st -> st { csConstants = symbolMapInsert name value (csConstants st) }

bindFunction :: String -> CompileM ()
bindFunction name = do
  rejectReservedSymbol "function" name
  modifyC $ \st -> st { csFunctions = symbolSetInsert name (csFunctions st) }

bindFunctionType :: String -> CType -> [Param] -> CompileM ()
bindFunctionType name retTy params = do
  rejectReservedSymbol "function" name
  modifyC $ \st -> st
    { csFunctions = symbolSetInsert name (csFunctions st)
    , csFunctionTypes = symbolMapInsert name (CFunc retTy (paramTypes params)) (csFunctionTypes st)
    }

-- Locals mask function declarations and global objects in every call context.
data NameBinding
  = LocalBinding Temp CType
  | GlobalBinding String CType
  | FunctionBinding (Maybe CType)
  | UnknownBinding

resolveName :: String -> CompileM NameBinding
resolveName name = do
  local <- getC (symbolMapLookup name . csVars)
  case local of
    Just binding -> pure binding
    Nothing -> do
      function <- lookupFunction name
      if function
        then FunctionBinding <$> lookupFunctionType name
        else do
          global <- lookupGlobalType name
          pure (maybe UnknownBinding (GlobalBinding name) global)

-- Bootstrap C permits calls without a prototype; object bindings never become
-- implicit functions. Type queries use resolveName without introducing names.
resolveCallee :: String -> CompileM NameBinding
resolveCallee name = do
  binding <- resolveName name
  case binding of
    UnknownBinding | allowsImplicitFunction name -> bindFunction name >> pure (FunctionBinding Nothing)
    _ -> pure binding

bindingType :: NameBinding -> Maybe CType
bindingType binding = case binding of
  LocalBinding _ ty -> Just ty
  GlobalBinding _ ty -> Just ty
  FunctionBinding ty -> ty
  UnknownBinding -> Nothing

isFunctionBinding :: NameBinding -> Bool
isFunctionBinding binding = case binding of
  FunctionBinding _ -> True
  _ -> False

lookupGlobalType :: String -> CompileM (Maybe CType)
lookupGlobalType name = getC (symbolMapLookup name . csGlobals)

lookupConstant :: String -> CompileM (Maybe Int)
lookupConstant name = getC (symbolMapLookup name . csConstants)

lookupFunction :: String -> CompileM Bool
lookupFunction name = getC (symbolSetMember name . csFunctions)

lookupFunctionType :: String -> CompileM (Maybe CType)
lookupFunctionType name = getC (symbolMapLookup name . csFunctionTypes)

lookupStruct :: String -> CompileM (Maybe (AggregateKind, [Field]))
lookupStruct name = getC (symbolMapLookup name . csStructs)

lookupStructSizeCache :: String -> CompileM (Maybe Int)
lookupStructSizeCache name = getC (symbolMapLookup name . csStructSizes)

cacheStructSize :: String -> Int -> CompileM ()
cacheStructSize name size =
  modifyC $ \st -> st { csStructSizes = symbolMapInsert name size (csStructSizes st) }

lookupStructMemberCache :: String -> String -> CompileM (Maybe (CType, Int))
lookupStructMemberCache structName fieldName = CompileM $ \st ->
  case symbolMapLookup structName (csStructMembers st) of
    Nothing -> StepOk Nothing st
    Just members -> StepOk (symbolMapLookup fieldName members) st

cacheStructMember :: String -> String -> (CType, Int) -> CompileM ()
cacheStructMember structName fieldName info =
  modifyC $ \st ->
  let members = case symbolMapLookup structName (csStructMembers st) of
        Just existing -> existing
        Nothing -> symbolMapEmpty
      members' = symbolMapInsert fieldName info members
  in st { csStructMembers = symbolMapInsert structName members' (csStructMembers st) }

targetBits :: CompileM Int
targetBits = getC csTargetBits

targetWordSize :: CompileM Int
targetWordSize = do
  bits <- targetBits
  pure (if bits == 32 then 4 else 8)

currentFunctionName :: CompileM (Maybe String)
currentFunctionName = getC csCurrentFunction

withCurrentFunction :: String -> CompileM a -> CompileM a
withCurrentFunction name action = CompileM $ \st ->
  case unCompileM action st { csCurrentFunction = Just name } of
    StepErr err -> StepErr err
    StepOk x st' -> StepOk x (st' { csCurrentFunction = csCurrentFunction st })

currentReturnType :: CompileM (Maybe CType)
currentReturnType = do
  mname <- currentFunctionName
  case mname of
    Nothing -> pure Nothing
    Just name -> do
      mty <- lookupFunctionType name
      case mty of
        Just (CFunc retTy _) -> pure (Just retTy)
        _ -> pure Nothing

-- Temps belong to one FunctionIr; block and data labels stay module-wide.
withFunctionScope :: CompileM a -> CompileM a
withFunctionScope action = CompileM $ \st ->
  case unCompileM action st { csNextTemp = 0, csVars = symbolMapEmpty, csLabels = symbolMapEmpty, csBreakTargets = [], csContinueTargets = [] } of
    StepErr err -> StepErr err
    StepOk x st' -> StepOk x (st'
      { csNextTemp = csNextTemp st
      , csVars = csVars st
      , csLabels = csLabels st
      , csBreakTargets = csBreakTargets st
      , csContinueTargets = csContinueTargets st
      })

withVarScope :: CompileM a -> CompileM a
-- The persistent map includes all visible locals. Restore its old root on
-- exit; the other lowering state (temps, data items, etc.) must survive.
withVarScope action = CompileM $ \st ->
  case unCompileM action st of
    StepErr err -> StepErr err
    StepOk x st' -> StepOk x (st' { csVars = csVars st })

withLoopTargets :: BlockId -> BlockId -> CompileM a -> CompileM a
withLoopTargets breakTarget continueTarget action = CompileM $ \st ->
  case unCompileM action st
    { csBreakTargets = breakTarget : csBreakTargets st
    , csContinueTargets = continueTarget : csContinueTargets st
    } of
    StepErr err -> StepErr err
    StepOk x st' -> StepOk x (st'
      { csBreakTargets = csBreakTargets st
      , csContinueTargets = csContinueTargets st
      })

withSwitch :: CType -> BlockId -> CompileM a -> CompileM (a, [(Maybe ([Instr], Operand), BlockId)])
withSwitch ty breakTarget action = CompileM $ \st ->
  case unCompileM action st { csBreakTargets = breakTarget : csBreakTargets st, csSwitch = Just (ty, []) } of
    StepErr err -> StepErr err
    StepOk x st' ->
      let labels = maybe [] (reverse . snd) (csSwitch st')
      in StepOk (x, labels) (st' { csBreakTargets = csBreakTargets st, csSwitch = csSwitch st })

currentSwitchType :: CompileM CType
currentSwitchType = do
  current <- getC csSwitch
  case current of
    Nothing -> throwC "case or default outside switch"
    Just (ty, _) -> pure ty

addSwitchLabel :: Maybe ([Instr], Operand) -> BlockId -> CompileM ()
addSwitchLabel value bid = modifyC $ \st ->
  st { csSwitch = fmap (\(ty, labels) -> (ty, (value, bid):labels)) (csSwitch st) }

currentBreakTarget :: CompileM (Maybe BlockId)
currentBreakTarget = getC (listHead . csBreakTargets)

currentContinueTarget :: CompileM (Maybe BlockId)
currentContinueTarget = getC (listHead . csContinueTargets)

listHead :: [a] -> Maybe a
listHead [] = Nothing
listHead (x:_) = Just x

labelBlock :: String -> CompileM BlockId
labelBlock name = CompileM $ \st -> case symbolMapLookup name (csLabels st) of
  Just bid -> StepOk bid st
  Nothing ->
    let n = csNextBlock st
        bid = BlockId n
    in StepOk bid (st { csNextBlock = n + 1, csLabels = symbolMapInsert name bid (csLabels st) })
