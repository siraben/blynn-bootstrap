(* Constant evaluation shared by #if, enums, assertions and static data.
   Two 32-bit limbs let a tagged VM represent the entire C integer range.
   Narrow results are always sign- or zero-extended to the high limb. *)
let limb = 65536 * 65536
let mask = limb - 1
let long_wide = ref true

let number wide unsigned hi lo =
  let low = lo land mask in
  let high = if wide then hi land mask
             else if unsigned || low < limb / 2 then 0 else mask in
  { hi = high; lo = low; wide = wide; unsigned = unsigned }

let small n = number false false 0 n
let nonzero n = n.hi <> 0 || n.lo <> 0
let to_int n = n.hi * limb + n.lo
let number_bytes n = list_append (int_bytes 4 n.lo) (int_bytes 4 n.hi)
let number_type n =
  if n.wide then (if n.unsigned then CUnsignedLongLong else CLongLong)
  else if n.unsigned then CUnsigned else CInt

let literal_rank text =
  let rec go i rank =
    if i >= bytes_length text then rank
    else (let c = bytes_get text i in
          go (i + 1) (if c = ch_l || c = ch_L then rank + 1 else rank)) in
  go (strip_int_suffix_end text) 0

let literal_number pp text =
  let rec limbs shift lo hi bytes = match bytes with
    | [] -> (lo, hi)
    | b :: rest ->
        if shift < 32 then limbs (shift + 8) (lo + (b lsl shift)) hi rest
        else limbs (shift + 8) lo (hi + (b lsl (shift - 32))) rest in
  let (lo, hi) = if bytes_length text < 9 then (parse_int text, 0)
                 else limbs 0 0 0 (natural_literal_bytes text) in
  let rank = literal_rank text in
  let decimal = bytes_get text 0 <> ch_0 in
  let unsigned = int_literal_is_unsigned text || hi >= limb / 2 ||
    (not pp && not decimal && rank = 0 && hi = 0 && lo >= limb / 2) in
  let wide = pp || rank >= 2 || (rank = 1 && !long_wide) || hi <> 0 ||
    (not unsigned && lo >= limb / 2) in
  number wide unsigned hi lo

let literal_type text =
  if bytes_length text < 9 && not (lit_is_int_suffix (bytes_get text (bytes_length text - 1)))
  then CInt
  else
    (let n = literal_number false text in
     if literal_rank text = 1 && n.wide = !long_wide then
       (if n.unsigned then CUnsignedLong else CLong)
     else number_type n)

let negate n = number n.wide n.unsigned (0 - n.hi - bool_to_int (n.lo <> 0)) (0 - n.lo)
let negative n = not n.unsigned && n.hi >= limb / 2
let plus a b =
  let lo = a.lo + b.lo in
  number a.wide a.unsigned (a.hi + b.hi + lo / limb) lo

let shift n count left =
  let rec go a i =
    if i <= 0 then a
    else if left then go (plus a a) (i - 1)
    else
      (let sign = if negative a then limb / 2 else 0 in
       let high = sign + a.hi / 2 in
       let low = (a.hi mod 2) * (limb / 2) + a.lo / 2 in
       go (number a.wide a.unsigned high low) (i - 1)) in
  go n (imin count 64)

let below a b = a.hi < b.hi || (a.hi = b.hi && a.lo < b.lo)

let divide a b remainder =
  let abs_word n =
    let v = if negative n then negate n else n in
    number true true v.hi v.lo in
  let x = abs_word a in
  let y = abs_word b in
  let rec go i q r =
    if i < 0 then (q, r)
    else
      (let bit = if i < 32 then (x.lo lsr i) land 1 else (x.hi lsr (i - 32)) land 1 in
       let next = plus (plus r r) (small bit) in
       let twice = plus q q in
       if below next y then go (i - 1) twice next
       else go (i - 1) (plus twice (small 1)) (plus next (negate y))) in
  let zero = number true true 0 0 in
  let (q, r) = go 63 zero zero in
  let value = if remainder then r else q in
  let neg = if remainder then negative a else negative a <> negative b in
  let result = if neg then negate value else value in
  number a.wide a.unsigned result.hi result.lo

let unary_number op n =
  if bytes_eq_str op "-" then negate n
  else if bytes_eq_str op "~" then number n.wide n.unsigned (mask lxor n.hi) (mask lxor n.lo)
  else if bytes_eq_str op "!" then small (bool_to_int (not (nonzero n)))
  else n

let binary_number op x y =
  let wide = x.wide || y.wide in
  let unsigned = (x.wide = wide && x.unsigned) || (y.wide = wide && y.unsigned) in
  let make = number wide unsigned in
  let a = make x.hi x.lo in
  let b = make y.hi y.lo in
  let truth flag = small (bool_to_int flag) in
  if bytes_eq_str op "+" then plus a b
  else if bytes_eq_str op "-" then plus a (negate b)
  else if bytes_eq_str op "*" then
    (let rec mul p m n =
       if not (nonzero n) then p
       else mul (if n.lo mod 2 = 0 then p else plus p m) (plus m m) (shift n 1 false) in
     mul (make 0 0) a (number true true b.hi b.lo))
  else if bytes_eq_str op "/" || bytes_eq_str op "%" then
    (if not (nonzero b) then die "division by zero in constant expression"
     else divide a b (bytes_eq_str op "%"))
  else if bytes_eq_str op "<<" then shift x y.lo true
  else if bytes_eq_str op ">>" then shift x y.lo false
  else if bytes_eq_str op "&" then make (a.hi land b.hi) (a.lo land b.lo)
  else if bytes_eq_str op "|" then make (a.hi lor b.hi) (a.lo lor b.lo)
  else if bytes_eq_str op "^" then make (a.hi lxor b.hi) (a.lo lxor b.lo)
  else if bytes_eq_str op "&&" then truth (nonzero a && nonzero b)
  else if bytes_eq_str op "||" then truth (nonzero a || nonzero b)
  else
    (let equal = a.hi = b.hi && a.lo = b.lo in
     let less = if negative a <> negative b then negative a else below a b in
     if bytes_eq_str op "==" then truth equal
     else if bytes_eq_str op "!=" then truth (not equal)
     else if bytes_eq_str op "<" then truth less
     else if bytes_eq_str op "<=" then truth (less || equal)
     else if bytes_eq_str op ">" then truth (not (less || equal))
     else if bytes_eq_str op ">=" then truth (not less)
     else die "invalid constant operator")

let ce_err = ref (bytes_create 0)
let ce_fail msg = ce_err := str_to_bytes msg; None

let parse_const_expr pp env toks =
  let rec expr minprec active ts =
    let rec climb lhs rest = match rest with
      | Tok (_, _, TkPunct op) :: tail ->
          let prec = binop_arith_prec op in
          if prec < minprec then Some (lhs, rest)
          else
            (let needed = active && not ((bytes_eq_str op "&&" && not (nonzero lhs)) ||
                                         (bytes_eq_str op "||" && nonzero lhs)) in
             match expr (prec + 1) needed tail with
             | Some (rhs, more) -> climb (if needed then binary_number op lhs rhs else lhs) more
             | None -> None)
      | _ -> Some (lhs, rest) in
    match ts with
    | Tok (_, _, TkInt text) :: rest -> climb (literal_number pp text) rest
    | Tok (_, _, TkChar text) :: rest -> climb (small (char_value text)) rest
    | Tok (_, _, TkIdent name) :: rest -> climb (opt_or (assoc_bytes name env) (small 0)) rest
    | Tok (_, _, TkPunct op) :: rest ->
        if bytes_eq_str op "(" then
          (match expr 0 active rest with
           | Some (v, Tok (_, _, TkPunct close) :: more) ->
               if bytes_eq_str close ")" then climb v more else ce_fail "expected )"
           | _ -> ce_fail "expected )")
        else if bytes_eq_any op ["+"; "-"; "!"; "~"] then
          (match expr 13 active rest with
           | Some (n, more) -> climb (unary_number op n) more
           | None -> None)
        else ce_fail "unsupported constant operator"
    | _ -> ce_fail "expected constant expression" in
  expr 0 true toks
