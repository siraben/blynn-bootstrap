(* Includes share macro definitions, but conditional frames belong to a file. *)
let inc_read_file path =
  let h = open_in (bytes_to_string path) in
  if h < 0 then None
  else
    (let b = buf_new 4096 in
     let rec go () =
       let c = read_byte h in
       if c >= 0 then (buf_push b c; go ()) in
     go ();
     close_chan h;
     Some (buf_take b))

let inc_directory path =
  let rec find i =
    if i < 0 then str_to_bytes "."
    else if bytes_get path i = ch_slash then bytes_sub path 0 i
    else find (i - 1) in
  find (bytes_length path - 1)

let inc_join dir name =
  if bytes_length name > 0 && bytes_get name 0 = ch_slash then name
  else
    (let b = buf_new (bytes_length dir + bytes_length name + 1) in
     buf_add_bytes b dir;
     (if bytes_length dir = 0 || bytes_get dir (bytes_length dir - 1) <> ch_slash then
        buf_push b ch_slash);
     buf_add_bytes b name;
     buf_take b)

let inc_operand macros line text =
  let raw = pp_trim text in
  let direct = bytes_length raw > 0 &&
    (bytes_get raw 0 = ch_lt || bytes_get raw 0 = ch_dquote) in
  let path = if direct then raw else
    (let b = buf_new 64 in
     let toks = pp_expand_tokens macros (lex_c raw) in
     list_iteri (fun i t ->
       ((if i > 0 && pp_space t then buf_push b ch_space);
        buf_add_bytes b (pp_text t))) toks;
     buf_take b) in
  let n = bytes_length path in
  if n > 2 && ((bytes_get path 0 = ch_lt && bytes_get path (n - 1) = ch_gt) ||
               (bytes_get path 0 = ch_dquote && bytes_get path (n - 1) = ch_dquote))
  then bytes_sub path 1 (n - 2)
  else pp_die_str line 1 "invalid #include operand"

let preprocess_file dirs defines input =
  let once = ref SymE in
  let out = buf_new 65536 in
  let pending = buf_new 4096 in
  (* An invocation can span lines. Expand it before changing the macro map. *)
  let flush macros =
    if pending.blen > 0 then
      (let toks = lex_c (buf_take pending) in
       buf_clear pending;
       list_iter (fun t -> (buf_add_bytes out (pp_text t); buf_push out ch_space))
         (pp_expand_tokens macros toks)) in
  let rec search name paths =
    match paths with
    | [] ->
        let b = buf_new 64 in
        buf_add_str b "hcpp: cannot find include file ";
        buf_add_bytes b (pp_show_quoted name);
        die_bytes (buf_take b)
    | dir :: rest ->
        let path = inc_join dir name in
        if sym_member path !once then None
        else
          (match inc_read_file path with
           | None -> search name rest
           | Some source -> Some (path, source)) in
  let rec file depth macros path source =
    if depth > 200 then die "hcpp: include nesting exceeds 200"
    else
      (pp_input := path;
       let src = strip_comments (splice_continuations source) in
       let n = bytes_length src in
       let rec first i stop =
         if i < stop && cc_is_space (bytes_get src i) then first (i + 1) stop else i in
       let rec lines line start i env frames =
         if i >= n && start >= n then
           (match frames with
            | [] -> env
            | _ -> pp_die_str line 1 "unterminated conditional directive")
         else if i < n && bytes_get src i <> ch_nl then lines line start (i + 1) env frames
         else
           (let j = first start i in
            let (next, fs) =
              if j < i && bytes_get src j = ch_hash then
                (flush env;
                 match pp_parse_directive (bytes_sub src j (i - j)) with
                 | Directive (name, rest) ->
                     if if_stack_active frames && bytes_eq_str name "include" then
                       (let header = inc_operand env line rest in
                        let updated = match search header (inc_directory path :: dirs) with
                          | None -> env
                          | Some (key, contents) -> file (depth + 1) env key contents in
                        pp_input := path;
                        (updated, frames))
                     else if if_stack_active frames && bytes_eq_str name "pragma" &&
                             bytes_eq_str (pp_trim rest) "once" then
                       (once := sym_insert path true !once; (env, frames))
                     else pp_directive env frames line name rest)
              else
                ((if if_stack_active frames then
                    (buf_add_slice pending src start (i - start); buf_push pending ch_nl));
                 (env, frames)) in
            lines (line + 1) (i + 1) (i + 1) next fs) in
       lines 1 0 0 macros []) in
  match inc_read_file input with
  | None -> die "hcpp: cannot read input"
  | Some source ->
      let macros = file 0 SymE input defines in
      let final = file 0 macros input source in
      flush final;
      buf_push out ch_nl;
      write_buf out

(* Host OCaml uses the prelude's conversion above; VM strings are bytes. *)
let bytes_to_string b = b
