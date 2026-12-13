(* The parser emits named layouts in declaration order, including those
   introduced by a cast or bound. Evaluate initializers at that point;
   lower bodies after registering all signatures for forward calls. *)
and build_m1ir_module prefix target decls =
  initial_compile_state prefix target;
  register_builtin_structs ();
  let data = list_concat_map register_decl decls in
  let functions = list_concat_map lower_definition decls in
  list_append data functions

and register_decl decl =
  match decl with
  | DGlobals globals -> list_concat_map register_global globals
  | DExternGlobals globals ->
      list_iter (fun item -> let (ty, name) = item in bind_global name ty) globals;
      []
  | DFunction (ty, name, params, _) -> register_signature ty name params
  | DPrototype (ty, name, params) -> register_signature ty name params
  | DStructDecl (is_union, name, fields) -> bind_struct name is_union fields; []
  | DTypeDecl -> []

and register_signature ty name params =
  bind_global name ty;
  bind_function_type name ty params;
  []

and register_global item =
  let (ty, name, init) = item in
  bind_global name ty;
  let values = global_data ty init in
  TopData (DataItem (name, values)) :: pending_data ()

and lower_definition decl =
  match decl with
  | DFunction (_, name, params, body) ->
      let locals = list_map (fun p -> match p with Param (_, key) -> key) params in
      register_implicit_calls locals body;
      let fn = lower_function name params body in
      TopFunction fn :: pending_data ()
  | _ -> []

and pending_data () =
  let items = !cs_data_items in
  cs_data_items := [];
  list_map (fun item -> TopData item) (list_rev items)
