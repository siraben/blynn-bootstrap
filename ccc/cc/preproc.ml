(* ccc part 70: token-level preprocessor; port of Hcc.IfFrame and
   Hcc.Preprocessor. PreprocessError is fatal here: the hcpp driver
   prefixes "INPUT:" and dies, so pp_die prints
   "<input>:<line>:<col>: <msg>" to stderr and exits 1 directly
   (pp_input is set by the driver before preprocess runs). *)

let pp_input = ref (bytes_create 0)

let pp_die line col msg =
  let b = buf_new 64 in
  buf_add_bytes b !pp_input;
  buf_push b ch_colon;
  buf_add_int b line;
  buf_push b ch_colon;
  buf_add_int b col;
  buf_add_str b ": ";
  buf_add_bytes b msg;
  die_bytes (buf_take b)

let pp_die_str line col s = pp_die line col (str_to_bytes s)

(* quoted rendering like Haskell's show; private copy of parser's
   show_quoted (the parser part is not in the ccpp concatenation) *)
let pp_show_quoted b =
  let out = buf_new (bytes_length b + 2) in
  buf_push out ch_dquote;
  let n = bytes_length b in
  iter_range 0 n
    (fun i ->
      (let c = bytes_get b i in
       (if c = ch_dquote || c = ch_bslash then buf_push out ch_bslash);
       buf_push out c));
  buf_push out ch_dquote;
  buf_take out

(* ---- IfFrame: parent, taken, active ---- *)

type ifframe = IfFrame of bool * bool * bool

let if_stack_active frames =
  match frames with
  | [] -> true
  | IfFrame (_, _, active) :: _ -> active

let push_if_frame frames cond =
  let parent = if_stack_active frames in
  let active = parent && cond in
  IfFrame (parent, active, active) :: frames

let replace_elif_frame frames cond =
  match frames with
  | [] -> None
  | IfFrame (parent, taken, _) :: rest ->
      let active = parent && not taken && cond in
      Some (IfFrame (parent, taken || active, active) :: rest)

let replace_else_frame frames =
  match frames with
  | [] -> None
  | IfFrame (parent, taken, _) :: rest ->
      Some (IfFrame (parent, true, parent && not taken) :: rest)

let pop_if_frame frames =
  match frames with
  | [] -> None
  | _ :: rest -> Some rest

(* ---- byte-string helpers over TextUtil ---- *)

let pp_drop_spaces b =
  let n = bytes_length b in
  let rec go i = if i < n && cc_is_space (bytes_get b i) then go (i + 1) else i in
  let s = go 0 in
  bytes_sub b s (n - s)

let pp_trim b =
  let n = bytes_length b in
  let rec fwd i = if i < n && cc_is_space (bytes_get b i) then fwd (i + 1) else i in
  let s = fwd 0 in
  let rec back i = if i > s && cc_is_space (bytes_get b (i - 1)) then back (i - 1) else i in
  let e = back n in
  bytes_sub b s (e - s)

(* (prefix of ident chars, rest) like span isIdentChar *)
let pp_span_ident b =
  let n = bytes_length b in
  let rec go i = if i < n && cc_is_ident_char (bytes_get b i) then go (i + 1) else i in
  let k = go 0 in
  (bytes_sub b 0 k, bytes_sub b k (n - k))

let pp_take_while_ident b =
  let n = bytes_length b in
  let rec go i = if i < n && cc_is_ident_char (bytes_get b i) then go (i + 1) else i in
  bytes_sub b 0 (go 0)

let pp_all_digits b =
  let n = bytes_length b in
  let rec go i = if i >= n then true else if cc_is_digit (bytes_get b i) then go (i + 1) else false in
  go 0

let pp_all_ident_chars b =
  let n = bytes_length b in
  let rec go i = if i >= n then true else if cc_is_ident_char (bytes_get b i) then go (i + 1) else false in
  go 0

let pp_ends_with_dots b =
  let n = bytes_length b in
  n >= 3 && bytes_get b (n - 1) = ch_dot && bytes_get b (n - 2) = ch_dot &&
  bytes_get b (n - 3) = ch_dot

let pp_name_elem name names = list_exists (fun n -> bytes_eq n name) names

(* ---- types ---- *)

(* Rescan preserves both disabled names and the space before each token. *)
type pptoken = PP of bytes list * bool * token
type macro =
  | ObjectMacro of bytes * pptoken list
  | FunctionMacro of bytes * bytes list * bytes option * pptoken list

type macroarg = MacroArg of pptoken list * pptoken list | Omitted
type directive = Directive of bytes * bytes

let pp_token t = match t with PP (_, _, tok) -> tok
let pp_space t = match t with PP (_, space, _) -> space
let pp_text t = token_text (tok_kind (pp_token t))
let pp_plain tok = PP ([], false, tok)
let pp_punct t s = match t with
  | PP (_, _, Tok (_, _, TkPunct p)) -> bytes_eq_str p s
  | _ -> false

let pp_tokens toks =
  let rec go line col rest acc = match rest with
    | [] -> list_rev acc
    | tok :: xs ->
        let (l, c, len) = match tok with Tok (l, c, k) -> (l, c, bytes_length (token_text k)) in
        go l (c + len) xs (PP ([], l <> line || c <> col, tok) :: acc) in
  go 1 1 toks []

let pp_leading space ts = match ts with
  | [] -> []
  | PP (hidden, _, tok) :: rest -> PP (hidden, space, tok) :: rest

let pp_rescan original names expansion tail =
  let (replacement, trailing) = expansion in
  let rec hide ts = match ts with
    | [] -> if trailing then pp_leading true tail else tail
    | PP (hidden, space, tok) :: rest ->
        PP (list_append hidden names, space, tok) :: hide rest in
  match replacement with
  | [] -> if pp_space original || trailing then pp_leading true tail else tail
  | first :: _ -> pp_leading (pp_space original || pp_space first) (hide replacement)

(* ---- directive text parsing ---- *)

let pp_parse_directive text =
  let t = pp_drop_spaces text in
  if bytes_length t > 0 && bytes_get t 0 = ch_hash then
    (let rest = pp_drop_spaces (bytes_sub t 1 (bytes_length t - 1)) in
     let n = bytes_length rest in
     let rec go i = if i < n && cc_is_ident_char (bytes_get rest i) then go (i + 1) else i in
     let k = go 0 in
     Directive (bytes_sub rest 0 k, pp_drop_spaces (bytes_sub rest k (n - k))))
  else Directive (bytes_create 0, bytes_create 0)

let pp_directive_name text =
  let t = pp_drop_spaces text in
  if bytes_length t > 0 && cc_is_ident_start (bytes_get t 0) then
    Some (pp_take_while_ident text)
  else None

(* ---- macro definition parsing ---- *)

let pp_lex_replacement text = pp_tokens (lex_c (pp_drop_spaces text))

let pp_take_macro_params line col text =
  let n = bytes_length text in
  let b = buf_new n in
  let rec go depth i =
    if i >= n then pp_die_str line col "unterminated macro parameter list"
    else
      (let c = bytes_get text i in
       if c = ch_rparen && depth = 1 then (buf_take b, bytes_sub text (i + 1) (n - i - 1))
       else if c = ch_rparen then (buf_push b c; go (depth - 1) (i + 1))
       else if c = ch_lparen then (buf_push b c; go (depth + 1) (i + 1))
       else (buf_push b c; go depth (i + 1))) in
  go 1 0

let pp_split_commas text =
  let n = bytes_length text in
  let cur = buf_new 16 in
  let rec go depth i acc =
    if i >= n then list_rev (buf_take cur :: acc)
    else
      (let c = bytes_get text i in
       if c = ch_comma && depth = 0 then
         (let piece = buf_take cur in
          buf_clear cur;
          go depth (i + 1) (piece :: acc))
       else if c = ch_lparen then (buf_push cur c; go (depth + 1) (i + 1) acc)
       else if c = ch_rparen then (buf_push cur c; go (imax 0 (depth - 1)) (i + 1) acc)
       else (buf_push cur c; go depth (i + 1) acc)) in
  go 0 0 []

let pp_trim_non_empty pieces =
  list_filter (fun t -> bytes_length t > 0) (list_map (fun p -> pp_trim p) pieces)

let pp_parse_macro_params line col text =
  let pieces = pp_trim_non_empty (pp_split_commas text) in
  let rec parse_pieces params variadic rest =
    match rest with
    | [] -> (list_rev params, variadic)
    | piece :: more ->
        if bytes_eq_str piece "..." then
          parse_pieces params (Some (str_to_bytes "__VA_ARGS__")) more
        else if pp_ends_with_dots piece then
          (let name = pp_trim (bytes_sub piece 0 (bytes_length piece - 3)) in
           if pp_all_ident_chars name && bytes_length name > 0 then
             parse_pieces params (Some name) more
           else
             (let b = buf_new 48 in
              buf_add_str b "bad variadic macro parameter: ";
              buf_add_bytes b piece;
              pp_die line col (buf_take b)))
        else if pp_all_ident_chars piece && bytes_length piece > 0 then
          parse_pieces (piece :: params) variadic more
        else
          (let b = buf_new 48 in
           buf_add_str b "bad macro parameter: ";
           buf_add_bytes b piece;
           pp_die line col (buf_take b)) in
  parse_pieces [] None pieces

let pp_parse_function_macro line col name text =
  let (param_text, body_text) = pp_take_macro_params line col text in
  let (params, variadic) = pp_parse_macro_params line col param_text in
  FunctionMacro (name, params, variadic, pp_lex_replacement body_text)

let pp_parse_macro_definition line col text =
  let t = pp_drop_spaces text in
  if bytes_length t > 0 && cc_is_ident_start (bytes_get t 0) then
    (let (name, after_name) = pp_span_ident t in
     if bytes_length after_name > 0 && bytes_get after_name 0 = ch_lparen then
       pp_parse_function_macro line col name
         (bytes_sub after_name 1 (bytes_length after_name - 1))
     else ObjectMacro (name, pp_lex_replacement after_name))
  else pp_die_str line col "#define without macro name"

let pp_macro_name macro =
  match macro with
  | ObjectMacro (name, _) -> name
  | FunctionMacro (name, _, _, _) -> name

(* ---- token helpers ---- *)

let pp_comma_token line col = pp_plain (Tok (line, col, TkPunct (str_to_bytes ",")))

let pp_join_variadic_args line col args =
  match args with
  | [] -> []
  | first :: rest ->
      let rec with_commas more =
        match more with
        | [] -> []
        | a :: r -> pp_comma_token line col :: list_append a (with_commas r) in
      list_append first (with_commas rest)

let pp_stringify_tokens toks =
  let out = buf_new 32 in
  buf_push out ch_dquote;
  let add_escaped text =
    iter_range 0 (bytes_length text)
      (fun i ->
        (let c = bytes_get text i in
         (if c = ch_bslash || c = ch_dquote then buf_push out ch_bslash);
         buf_push out c)) in
  list_iteri
    (fun i t ->
      ((if i > 0 && pp_space t then buf_push out ch_space);
       add_escaped (pp_text t)))
    toks;
  buf_push out ch_dquote;
  buf_take out

let pp_paste_tokens line col left right =
  let b = buf_new 16 in
  buf_add_bytes b (pp_text left);
  buf_add_bytes b (pp_text right);
  match lex_c (buf_take b) with
  | [Tok (_, _, kind)] -> pp_plain (Tok (line, col, kind))
  | _ -> pp_die_str line col "token paste did not form one token"

let pp_argument args tok = match tok with
  | PP (_, _, Tok (_, _, TkIdent name)) -> sym_lookup name args
  | _ -> None

let pp_piece args paste tok = match pp_argument args tok with
  | Some (MacroArg (raw, expanded)) -> pp_leading (pp_space tok) (if paste then raw else expanded)
  | Some Omitted -> []
  | None -> [tok]

let pp_substitute line col args body =
  let rec paste lhs rest = match rest with
    | op :: right :: more ->
        if pp_punct op "##" then
          (let rhs = pp_piece args true right in
           let joined = match (lhs, rhs) with
             | ([], _) -> rhs
             | (last :: before, _) ->
                 if pp_punct last "," then
                   (match pp_argument args right with
                    | Some Omitted -> before
                    | _ -> list_rev_append rhs lhs)
                 else (match rhs with
                   | [] -> lhs
                   | first :: tail ->
                       let token = pp_paste_tokens line col last first in
                       list_rev_append tail (pp_leading (pp_space last) (token :: before))) in
           paste joined more)
        else (list_rev lhs, rest)
    | _ -> (list_rev lhs, rest) in
  let rec go acc pending rest = match rest with
    | [] -> (list_rev acc, pending)
    | tok :: more ->
        let space = pending || pp_space tok in
        let (piece, tail) = match more with
          | next :: xs ->
              if pp_punct tok "#" && is_some (pp_argument args next) then
                (let text = pp_stringify_tokens (pp_piece args true next) in
                 ([pp_plain (Tok (line, col, TkString text))], xs))
              else if pp_punct next "##" then paste (list_rev (pp_piece args true tok)) more
              else (pp_piece args false tok, more)
          | [] -> (pp_piece args false tok, []) in
        (match piece with
         | [] -> go acc space tail
         | _ -> go (list_rev_append (pp_leading space piece) acc) false tail) in
  go [] false body

let rec pp_replace_defined_operators macros toks =
  match toks with
  | [] -> []
  | tok :: xs ->
      (match tok with
       | Tok (line, col, TkIdent name) ->
           if bytes_eq_str name "defined" then
             (let defined_token nm =
                Tok (line, col,
                     TkInt (str_to_bytes (if sym_member nm macros then "1" else "0"))) in
              match xs with
              | Tok (_, _, TkPunct p1) :: rest1 ->
                  if bytes_eq_str p1 "(" then
                    (match rest1 with
                     | Tok (_, _, TkIdent nm) :: Tok (_, _, TkPunct p2) :: rest2 ->
                         if bytes_eq_str p2 ")" then
                           defined_token nm :: pp_replace_defined_operators macros rest2
                         else pp_die_str line col "bad defined operator in #if expression"
                     | _ -> pp_die_str line col "bad defined operator in #if expression")
                  else pp_die_str line col "bad defined operator in #if expression"
              | Tok (_, _, TkIdent nm) :: rest1 ->
                  defined_token nm :: pp_replace_defined_operators macros rest1
              | _ -> pp_die_str line col "bad defined operator in #if expression")
           else tok :: pp_replace_defined_operators macros xs
       | _ -> tok :: pp_replace_defined_operators macros xs)

(* ---- the expansion / directive engine ---- *)

let rec pp_eval_if macros text =
  let replaced = pp_replace_defined_operators macros (lex_c text) in
  let expanded = list_map pp_token (pp_expand_tokens macros replaced) in
  match parse_const_expr true [] expanded with
  | Some (value, []) -> nonzero value
  | Some (_, tok :: _) ->
      (match tok with
       | Tok (tl, tc, kind) ->
           let b = buf_new 64 in
           buf_add_str b "trailing tokens in #if expression near ";
           buf_add_bytes b (pp_show_quoted (token_text kind));
           pp_die tl tc (buf_take b))
  | None -> pp_die 1 1 !ce_err

and pp_expand_tokens macros toks =
  pp_expand macros (pp_tokens toks) []

and pp_expand macros source acc =
  match source with
  | [] -> list_rev acc
  | tok :: tail ->
      (match tok with
       | PP (hidden, _, Tok (line, col, TkIdent name)) ->
           (match sym_lookup name macros with
            | None -> pp_expand macros tail (tok :: acc)
            | Some macro ->
                if pp_name_elem name hidden then pp_expand macros tail (tok :: acc)
                else pp_expand_macro macros hidden tok line col name macro tail acc)
       | _ -> pp_expand macros tail (tok :: acc))

and pp_expand_macro macros hidden original line col name macro rest acc =
  match macro with
  | ObjectMacro (_, body) ->
      let replacement = pp_substitute line col SymE body in
      pp_expand macros (pp_rescan original (name :: hidden) replacement rest) acc
  | FunctionMacro (_, params, variadic, body) ->
      (match rest with
       | PP (_, _, Tok (_, _, TkPunct p)) :: after_open ->
           if bytes_eq_str p "(" then
             (let (args, closing, tail) = pp_collect_args_go line col 1 [] [] after_open in
              (* Only names hidden at both ends of an invocation stay hidden.
                 A replacement can supply the callee but not its arguments. *)
              let shared = list_filter (fun n -> pp_name_elem n closing) hidden in
              let bound = pp_bind_macro_args macros line col params variadic args in
              let replaced = pp_substitute line col bound body in
              pp_expand macros (pp_rescan original (name :: shared) replaced tail) acc)
           else pp_expand macros rest (original :: acc)
       | _ -> pp_expand macros rest (original :: acc))

and pp_collect_args_go line col depth current args rest =
  match rest with
  | [] -> pp_die_str line col "unterminated macro invocation"
  | tok :: xs ->
      (match tok with
       | PP (hidden, _, Tok (_, _, TkPunct p)) ->
           if bytes_eq_str p ")" && depth = 1 then
             (let final_args =
                match (args, current) with
                | ([], []) -> []
                | _ -> list_rev (list_rev current :: args) in
              (final_args, hidden, xs))
           else if bytes_eq_str p ")" then
             pp_collect_args_go line col (depth - 1) (tok :: current) args xs
           else if bytes_eq_str p "(" then
             pp_collect_args_go line col (depth + 1) (tok :: current) args xs
           else if bytes_eq_str p "," && depth = 1 then
             pp_collect_args_go line col depth [] (list_rev current :: args) xs
           else pp_collect_args_go line col depth (tok :: current) args xs
       | _ -> pp_collect_args_go line col depth (tok :: current) args xs)

and pp_bind_macro_args macros line col params variadic args =
  let args = match (params, args) with
    | (_ :: _, []) -> [[]]
    | _ -> args in
  let argument raw = MacroArg (raw, pp_expand macros raw []) in
  let rec bind env ps actuals =
    match (ps, actuals, variadic) with
    | (p :: more, a :: rest, _) -> bind (sym_insert p (argument a) env) more rest
    | ([], [], None) -> env
    | ([], [], Some v) -> sym_insert v Omitted env
    | ([], rest, Some v) -> sym_insert v (argument (pp_join_variadic_args line col rest)) env
    | _ -> pp_die_str line col "wrong number of macro arguments" in
  bind SymE params args

let pp_directive macros frames line name rest =
  let active = if_stack_active frames in
  let require_name () =
    match pp_directive_name rest with
    | Some nm -> nm
    | None -> pp_die_str line 1 "missing macro name" in
  let update changed =
    match changed with
    | Some fs -> (macros, fs)
    | None -> pp_die_str line 1 "unmatched conditional directive" in
  if bytes_eq_any name ["ifdef"; "ifndef"] then
    (let cond = active && sym_member (require_name ()) macros in
     (macros, push_if_frame frames (cond <> bytes_eq_str name "ifndef")))
  else if bytes_eq_str name "if" then
    (macros, push_if_frame frames (active && pp_eval_if macros rest))
  else if bytes_eq_str name "elif" then
    (let eligible = match frames with
       | IfFrame (parent, taken, _) :: _ -> parent && not taken
       | [] -> false in
     update (replace_elif_frame frames (eligible && pp_eval_if macros rest)))
  else if bytes_eq_str name "else" then update (replace_else_frame frames)
  else if bytes_eq_str name "endif" then update (pop_if_frame frames)
  else if not active || bytes_length name = 0 || pp_all_digits name ||
          bytes_eq_any name ["line"; "pragma"] then (macros, frames)
  else if bytes_eq_str name "define" then
    (let macro = pp_parse_macro_definition line 1 rest in
     (sym_insert (pp_macro_name macro) macro macros, frames))
  else if bytes_eq_str name "undef" then (sym_delete (require_name ()) macros, frames)
  else
    (let b = buf_new 48 in
     buf_add_str b "unsupported directive: #";
     buf_add_bytes b name;
     pp_die line 1 (buf_take b))
