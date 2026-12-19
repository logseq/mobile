val has_hidden_properties : Datascript.db -> int -> bool

val render : ?defer_values:bool -> Datascript.db -> owner:string ->
  encode_block:(Cache_model.block -> Yojson.Basic.t) -> (Yojson.Basic.t, string) result

val mutation : Datascript.db -> now:int -> fresh_uuid:(unit -> string) ->
  Yojson.Basic.t -> (Pending_ops.pending_intent, string) result
