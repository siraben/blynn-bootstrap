module LowerRegisters
  ( registerTypeIntros
  , registerExternGlobals
  , registerExprIntros
  , registerDiscardedExprIntros
  ) where

import Base
import TypesAst
import CompileM

registerExternGlobals :: [(CType, String)] -> CompileM ()
registerExternGlobals = mapM_ $ \(ty, name) -> do
    registerTypeIntros ty
    bindGlobal name ty

registerFieldIntrosIn :: Bool -> [Field] -> CompileM ()
registerFieldIntrosIn unevaluated = mapM_ $ \(Field ty _) -> registerTypeIntrosIn unevaluated ty

registerTypeIntros :: CType -> CompileM ()
registerTypeIntros = registerTypeIntrosIn False

registerTypeIntrosIn :: Bool -> CType -> CompileM ()
registerTypeIntrosIn unevaluated ty = case ty of
  CPtr inner -> registerTypeIntrosIn unevaluated inner
  CArray inner bound -> do
    registerTypeIntrosIn unevaluated inner
    maybe (pure ()) (registerExprIntrosIn unevaluated) bound
  CFunc ret params -> do
    registerTypeIntrosIn unevaluated ret
    mapM_ (registerTypeIntrosIn unevaluated) params
  CStructNamed name fields -> do
    registerFieldIntrosIn unevaluated fields
    bindStruct name StructKind fields
  CUnionNamed name fields -> do
    registerFieldIntrosIn unevaluated fields
    bindStruct name UnionKind fields
  CStructDef fields ->
    registerFieldIntrosIn unevaluated fields
  CUnionDef fields ->
    registerFieldIntrosIn unevaluated fields
  _ -> pure ()

-- Type queries may skip operands whose types do not affect the result. Preserve
-- their syntactic introductions without evaluating them. Resolve calls here at
-- sizeof boundaries and in discarded bootstrap diagnostic arguments; evaluated
-- expressions register types at each cast and sizeof node, not ahead of lowering.
registerExprIntros :: Expr -> CompileM ()
registerExprIntros = registerExprIntrosIn False

-- Bootstrap diagnostics discard values, not the declarations implied by calls.
registerDiscardedExprIntros :: Expr -> CompileM ()
registerDiscardedExprIntros = registerExprIntrosIn True

registerExprIntrosIn :: Bool -> Expr -> CompileM ()
registerExprIntrosIn unevaluated expr =
  let registerExpr = registerExprIntrosIn unevaluated
      registerType = registerTypeIntrosIn unevaluated
  in case expr of
    ECall callee args -> do
      case (unevaluated, callee) of
        (True, EVar name) -> resolveCallee name >> pure ()
        _ -> registerExpr callee
      mapM_ registerExpr args
    EIndex base index -> registerExpr base >> registerExpr index
    EMember base _ -> registerExpr base
    EPtrMember base _ -> registerExpr base
    EUnary _ value -> registerExpr value
    ESizeofExpr value -> registerExprIntrosIn True value
    ESizeofType ty -> registerTypeIntrosIn True ty
    ECast ty value -> registerType ty >> registerExpr value
    EPostfix _ value -> registerExpr value
    EBinary _ left right -> registerExpr left >> registerExpr right
    ECond cond yes no -> do
      registerExpr cond
      registerExpr yes
      registerExpr no
    EAssign left right -> registerExpr left >> registerExpr right
    ECompoundAssign _ left right -> registerExpr left >> registerExpr right
    EInitList values -> mapM_ registerExpr values
    _ -> pure ()
