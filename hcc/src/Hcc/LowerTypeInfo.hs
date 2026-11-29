module LowerTypeInfo
  ( aggregateFields
  , isAggregateType
  , isPointerType
  , isSignedIntegerType
  , isIntegerType
  , isFloatingType
  , isUnsignedType
  ) where

import Base
import BootstrapTypes
import TypesAst
import CompileM

aggregateFields :: CType -> CompileM (Maybe (AggregateKind, [Field]))
aggregateFields ty = case ty of
  CStructDef fields -> pure (Just (StructKind, fields))
  CUnionDef fields -> pure (Just (UnionKind, fields))
  CStructNamed _ fields -> pure (Just (StructKind, fields))
  CUnionNamed _ fields -> pure (Just (UnionKind, fields))
  CStruct name -> lookupStruct name
  CUnion name -> lookupStruct name
  CNamed name -> lookupStruct name
  _ -> pure Nothing

isAggregateType :: CType -> Bool
isAggregateType ty = case ty of
  CArray _ _ -> True
  CStruct _ -> True
  CUnion _ -> True
  CStructNamed _ _ -> True
  CUnionNamed _ _ -> True
  CStructDef _ -> True
  CUnionDef _ -> True
  _ -> False

isPointerType :: CType -> Bool
isPointerType ty = case ty of
  CPtr _ -> True
  CNamed name -> isPointerLikeName name
  _ -> False

isSignedIntegerType :: CType -> Bool
isSignedIntegerType ty = case ty of
  CChar -> True
  CShort -> True
  CInt -> True
  CLong -> True
  CLongLong -> True
  CEnum _ -> True
  CNamed name -> isSignedNamedInteger name
  _ -> False

isIntegerType :: CType -> Bool
isIntegerType ty = case ty of
  CChar -> True
  CShort -> True
  CUnsignedChar -> True
  CUnsignedShort -> True
  CInt -> True
  CUnsigned -> True
  CLong -> True
  CUnsignedLong -> True
  CLongLong -> True
  CUnsignedLongLong -> True
  CBool -> True
  CEnum _ -> True
  CNamed name -> isNamedInteger name
  _ -> False

isFloatingType :: CType -> Bool
isFloatingType ty = case ty of
  CFloat -> True
  CDouble -> True
  CLongDouble -> True
  _ -> False

isUnsignedType :: CType -> Bool
isUnsignedType ty = case ty of
  CUnsigned -> True
  CUnsignedChar -> True
  CUnsignedShort -> True
  CUnsignedLong -> True
  CUnsignedLongLong -> True
  CBool -> True
  CPtr _ -> True
  CArray _ _ -> True
  CNamed name -> isNamedInteger name && not (isSignedNamedInteger name)
  _ -> False
