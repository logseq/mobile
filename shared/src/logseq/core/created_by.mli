type identity = { uuid : string; username : string; email : string; full_name : string; avatar : string }
type graph_profile = { display_name : string; hide_photo : bool }
val property : string
val of_token : string -> identity option
val set_graph_profile : string -> graph_profile -> Pending_ops.pending_intent
val graph_profile : Datascript.db -> string -> graph_profile
val additions : identity -> Datascript.tx_report -> Datascript.tx_op list
