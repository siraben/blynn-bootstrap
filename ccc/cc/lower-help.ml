(* ccc part 45: lowering helpers; ports of Hcc.LowerBuiltins,
   Hcc.LowerDataValues, Hcc.LowerLiterals, Hcc.LowerParams,
   Hcc.LowerTypeInfo, Hcc.LowerSwitchHelpers, Hcc.LowerImplicit and
   Hcc.LowerBootstrap. These call only the foundation and each other;
   they precede the 50-/52-/54-/56- Lower group. *)

(* ---- Hcc.LowerBuiltins ---- *)

let builtin_constant name =
  if bytes_eq_str name "NULL" then Some 0
  else if bytes_eq_str name "__null" then Some 0
  else if bytes_eq_str name "__LINE__" then Some 0
  else if bytes_eq_str name "char" then Some 1
  else if bytes_eq_str name "short" then Some 2
  else if bytes_eq_str name "int" then Some 4
  else if bytes_eq_str name "long" then Some 8
  else None

let is_ignored_side_effect_call name =
  bytes_eq_any name ["asm"; "oputs"; "eputs"]

let is_signed_named_integer name =
  bytes_eq_any name
    ["signed_short"; "int8_t"; "int16_t"; "int32_t"; "int64_t"; "ssize_t";
     "time_t"; "ptrdiff_t"; "intptr_t"; "Elf32_Sword"; "Elf64_Sword";
     "Elf32_Sxword"; "Elf64_Sxword"]

let named_integer_size name =
  if bytes_eq_str name "int8_t" then Some 1
  else if bytes_eq_str name "uint8_t" then Some 1
  else if bytes_eq_str name "signed_short" then Some 2
  else if bytes_eq_str name "unsigned_short" then Some 2
  else if bytes_eq_str name "int16_t" then Some 2
  else if bytes_eq_str name "uint16_t" then Some 2
  else if bytes_eq_str name "Elf32_Half" then Some 2
  else if bytes_eq_str name "Elf64_Half" then Some 2
  else if bytes_eq_str name "Elf32_Section" then Some 2
  else if bytes_eq_str name "Elf64_Section" then Some 2
  else if bytes_eq_str name "Elf32_Versym" then Some 2
  else if bytes_eq_str name "Elf64_Versym" then Some 2
  else if bytes_eq_str name "int32_t" then Some 4
  else if bytes_eq_str name "uint32_t" then Some 4
  else if bytes_eq_str name "Elf32_Word" then Some 4
  else if bytes_eq_str name "Elf64_Word" then Some 4
  else if bytes_eq_str name "Elf32_Sword" then Some 4
  else if bytes_eq_str name "Elf64_Sword" then Some 4
  else if bytes_eq_str name "Elf32_Addr" then Some 4
  else if bytes_eq_str name "Elf32_Off" then Some 4
  else if bytes_eq_str name "unsigned_long" then Some 8
  else if bytes_eq_str name "int64_t" then Some 8
  else if bytes_eq_str name "uint64_t" then Some 8
  else if bytes_eq_str name "size_t" then Some 8
  else if bytes_eq_str name "ssize_t" then Some 8
  else if bytes_eq_str name "time_t" then Some 8
  else if bytes_eq_str name "ptrdiff_t" then Some 8
  else if bytes_eq_str name "intptr_t" then Some 8
  else if bytes_eq_str name "uintptr_t" then Some 8
  else if bytes_eq_str name "addr_t" then Some 8
  else if bytes_eq_str name "Elf32_Xword" then Some 8
  else if bytes_eq_str name "Elf32_Sxword" then Some 8
  else if bytes_eq_str name "Elf64_Xword" then Some 8
  else if bytes_eq_str name "Elf64_Sxword" then Some 8
  else if bytes_eq_str name "Elf64_Addr" then Some 8
  else if bytes_eq_str name "Elf64_Off" then Some 8
  else None

(* ---- Hcc.LowerDataValues ---- *)

let rec zero_data n = if n <= 0 then [] else DByte 0 :: zero_data (n - 1)

let bytes_data values = list_map (fun byte -> DByte byte) values

(* ---- Hcc.LowerLiterals ---- *)

let exceeds_signed_int bytes =
  match bytes with
  | _ :: _ :: _ :: b3 :: b4 :: b5 :: b6 :: b7 :: _ ->
      b4 <> 0 || b5 <> 0 || b6 <> 0 || b7 <> 0 || b3 >= 128
  | _ -> false

let parse_int_bytes text =
  let bytes =
    natural_literal_bytes (bytes_sub text 0 (strip_int_suffix_end text)) in
  if exceeds_signed_int bytes then Some bytes else None

let int_const_operand text =
  match parse_int_bytes text with
  | Some bytes -> OImmBytes bytes
  | None -> OImm (parse_int text)

let float_const_operand text =
  OImmBytes (float_literal_bytes (float_literal_size text) text)

let lower_bin_op op =
  if bytes_eq_str op "+" then Some irop_add
  else if bytes_eq_str op "-" then Some irop_sub
  else if bytes_eq_str op "*" then Some irop_mul
  else if bytes_eq_str op "/" then Some irop_div
  else if bytes_eq_str op "%" then Some irop_mod
  else if bytes_eq_str op "<<" then Some irop_shl
  else if bytes_eq_str op ">>" then Some irop_shr
  else if bytes_eq_str op "==" then Some irop_eq
  else if bytes_eq_str op "!=" then Some irop_ne
  else if bytes_eq_str op "&" then Some irop_and
  else if bytes_eq_str op "|" then Some irop_or
  else if bytes_eq_str op "^" then Some irop_xor
  else if bytes_eq_str op "&&" then Some irop_and
  else if bytes_eq_str op "||" then Some irop_or
  else None

(* ---- Hcc.LowerParams ---- *)

(* Capture every incoming argument before conversions can clobber registers.
   A _Bool's address must refer to its canonical value, not the raw argument. *)
let lower_params params =
  let rec go index conversions ps =
    match ps with
    | [] -> list_rev conversions
    | Param (ty, name) :: rest ->
        let raw = fresh_temp () in
        let (temp, next) = match ty with
          | CBool ->
              let dest = fresh_temp () in
              (dest, IBin (dest, irop_ne, OTemp raw, OImm 0) :: conversions)
          | _ -> (raw, conversions) in
        bind_var name temp ty;
        IParam (raw, index) :: go (index + 1) next rest in
  go 0 [] params

(* ---- Hcc.LowerTypeInfo ---- *)

let aggregate_fields ty =
  match ty with
  | CStructDef fields -> Some (false, fields)
  | CUnionDef fields -> Some (true, fields)
  | CStruct name -> lookup_struct name
  | CUnion name -> lookup_struct name
  | CNamed name -> lookup_struct name
  | _ -> None

let is_aggregate_type ty =
  match ty with
  | CArray (_, _) -> true
  | CStruct _ -> true
  | CUnion _ -> true
  | CStructDef _ -> true
  | CUnionDef _ -> true
  | _ -> false

let is_pointer_type ty =
  match ty with
  | CPtr _ -> true
  | CNamed name -> bytes_eq_str name "intptr_t" || bytes_eq_str name "uintptr_t"
  | _ -> false

(* A switch owns dispatch, not the statements between labels. *)
let switch_targets = ref None

let switch_label value =
  match !switch_targets with
  | None -> cc_throw_str "case or default outside switch"
  | Some (cases, fallback) ->
      let bid = fresh_block () in
      (match value with
       | Some expr -> cases := (expr, bid) :: !cases
       | None ->
           (match !fallback with
            | None -> fallback := Some bid
            | Some _ -> cc_throw_str "duplicate default label"));
      bid

(* ---- Hcc.LowerImplicit ---- *)

(* the reference's foldM over statements *)
let rec register_implicit_calls locals stmts =
  let _ = list_fold_left (fun ls stmt -> register_implicit_calls_stmt ls stmt) locals stmts in
  ()

and register_implicit_calls_stmt locals stmt =
  match stmt with
  | SDecls decls -> register_implicit_calls_decls locals decls
  | SReturn expr -> (maybe_register_implicit_calls_expr locals expr; locals)
  | SExpr expr -> (register_implicit_calls_expr locals expr; locals)
  | SIf (cond, yes, no) ->
      (register_implicit_calls_expr locals cond;
       register_implicit_calls locals yes;
       register_implicit_calls locals no;
       locals)
  | SWhile (cond, body) ->
      (register_implicit_calls_expr locals cond;
       register_implicit_calls locals body;
       locals)
  | SDoWhile (body, cond) ->
      (register_implicit_calls locals body;
       register_implicit_calls_expr locals cond;
       locals)
  | SFor (init_expr, cond_expr, step_expr, body) ->
      (maybe_register_implicit_calls_expr locals init_expr;
       maybe_register_implicit_calls_expr locals cond_expr;
       maybe_register_implicit_calls_expr locals step_expr;
       register_implicit_calls locals body;
       locals)
  | SSwitch (value, body) ->
      (register_implicit_calls_expr locals value;
       register_implicit_calls locals body;
       locals)
  | SCase expr -> (register_implicit_calls_expr locals expr; locals)
  | SBlock body -> (register_implicit_calls locals body; locals)
  | _ -> locals

and register_implicit_calls_decls locals decls =
  list_fold_left
    (fun ls decl ->
      (let (_, name, init_expr) = decl in
       let next = name :: ls in
       maybe_register_implicit_calls_expr next init_expr;
       next))
    locals decls

and maybe_register_implicit_calls_expr locals expr =
  match expr with
  | None -> ()
  | Some value -> register_implicit_calls_expr locals value

and register_implicit_calls_expr locals expr =
  match expr with
  | ECall (EVar name, args) ->
      ((if list_exists (fun n -> bytes_eq n name) locals || is_ignored_side_effect_call name then ()
        else
          (match lookup_global_type name with
           | Some _ -> ()
           | None -> bind_function name));
       register_implicit_calls_exprs locals args)
  | ECall (callee, args) ->
      (register_implicit_calls_expr locals callee;
       register_implicit_calls_exprs locals args)
  | EIndex (base, ix) ->
      (register_implicit_calls_expr locals base;
       register_implicit_calls_expr locals ix)
  | EMember (base, _) -> register_implicit_calls_expr locals base
  | EPtrMember (base, _) -> register_implicit_calls_expr locals base
  | EUnary (_, value) -> register_implicit_calls_expr locals value
  | ESizeofExpr value -> register_implicit_calls_expr locals value
  | ECast (_, value) -> register_implicit_calls_expr locals value
  | EPostfix (_, value) -> register_implicit_calls_expr locals value
  | EBinary (_, left, right) ->
      (register_implicit_calls_expr locals left;
       register_implicit_calls_expr locals right)
  | ECond (cond, yes, no) ->
      (register_implicit_calls_expr locals cond;
       register_implicit_calls_expr locals yes;
       register_implicit_calls_expr locals no)
  | EAssign (left, right) ->
      (register_implicit_calls_expr locals left;
       register_implicit_calls_expr locals right)
  | ECompoundAssign (_, left, right) ->
      (register_implicit_calls_expr locals left;
       register_implicit_calls_expr locals right)
  | _ -> ()

and register_implicit_calls_exprs locals exprs =
  list_iter (fun e -> register_implicit_calls_expr locals e) exprs

(* ---- Hcc.LowerBootstrap ---- *)

let tm_fields =
  [Field (CInt, str_to_bytes "tm_sec");
   Field (CInt, str_to_bytes "tm_min");
   Field (CInt, str_to_bytes "tm_hour");
   Field (CInt, str_to_bytes "tm_mday");
   Field (CInt, str_to_bytes "tm_mon");
   Field (CInt, str_to_bytes "tm_year");
   Field (CInt, str_to_bytes "tm_wday");
   Field (CInt, str_to_bytes "tm_yday");
   Field (CInt, str_to_bytes "tm_isdst")]

let timeval_fields =
  [Field (CLong, str_to_bytes "tv_sec");
   Field (CLong, str_to_bytes "tv_usec")]

let file_struct_fields =
  [Field (CInt, str_to_bytes "fd");
   Field (CInt, str_to_bytes "bufmode");
   Field (CInt, str_to_bytes "bufpos");
   Field (CInt, str_to_bytes "file_pos");
   Field (CInt, str_to_bytes "buflen");
   Field (CPtr CChar, str_to_bytes "buffer");
   Field (CPtr (CStruct (str_to_bytes "__IO_FILE")), str_to_bytes "next");
   Field (CPtr (CStruct (str_to_bytes "__IO_FILE")), str_to_bytes "prev")]

let register_builtin_structs () =
  bind_struct (str_to_bytes "tm") false tm_fields;
  bind_struct (str_to_bytes "timeval") false timeval_fields;
  bind_struct (str_to_bytes "__IO_FILE") false file_struct_fields;
  bind_struct (str_to_bytes "FILE") false file_struct_fields
