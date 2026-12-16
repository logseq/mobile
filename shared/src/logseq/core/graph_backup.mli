(** Called exclusively on the serial core queue, with private host staging. *)
val prepare : active_path:string -> projection_path:string -> graph_id:string -> staging_path:string -> model:Cache_model.model -> (unit, string) result
val restore : staging_path:string -> graph_id:string -> original_graph_id:string -> name:string -> (unit, string) result
