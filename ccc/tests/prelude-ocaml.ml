(* Host OCaml implementations of the VM primitives. *)
type channel = Free | Input of in_channel | Output of out_channel
let channels = Array.make 256 Free
let () =
  channels.(0) <- Input stdin;
  channels.(1) <- Output stdout;
  channels.(2) <- Output stderr

let open_chan make path =
  match Array.find_index (( = ) Free) channels with
  | None -> -1
  | Some h ->
      try channels.(h) <- make path; h with Sys_error _ -> -1

let open_in = open_chan (fun path -> Input (open_in_bin path))
let open_out = open_chan (fun path -> Output (open_out_bin path))
let close_chan h =
  match channels.(h) with
  | Free -> invalid_arg "close_chan"
  | _ when h < 3 -> ()
  | Input c -> close_in c; channels.(h) <- Free
  | Output c -> close_out c; channels.(h) <- Free

let read_byte h = match channels.(h) with
  | Input c -> (try input_byte c with End_of_file -> -1)
  | _ -> invalid_arg "read_byte"

let write_byte h b = match channels.(h) with
  | Output c -> output_byte c b
  | _ -> invalid_arg "write_byte"

let bytes_create n = Bytes.make n '\000'
let bytes_length = Bytes.length
let bytes_get = Bytes.get_uint8
let bytes_set = Bytes.set_uint8
let bytes_of_string = Bytes.of_string
let bytes_to_string = Bytes.to_string
let string_length = String.length
let string_get = String.get_uint8
let array_make = Array.make
let array_get = Array.get
let array_set = Array.set
let array_length = Array.length
let arg_count () = Array.length Sys.argv - 1
let arg_get i = Sys.argv.(i + 1)
let cons = List.cons
let nil = []
let null = List.is_empty
let hd = List.hd
let tl = List.tl
let pair a b = (a, b)
