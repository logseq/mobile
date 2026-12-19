(lang dune 3.17)

(name logseq)

(generate_opam_files true)

(package
 (name logseq)
 (synopsis "Logseq mobile core backed by DataScript OCaml")
 (maintainers "Logseq <hello@logseq.com>")
 (authors "Logseq")
 (license "AGPL-3.0-only")
 (allow_empty)
 (depends
  (ocaml (= 5.5.2))
  (dune (= 3.24.2))
  datascript_ocaml
  datascript-ocaml-native
  melange-edn-native
  melange-transit-native
  lui
  ocaml-signal
  ctypes
  ctypes-foreign
  (alcotest :with-test)
  (drive :with-test)
  mldoc
  ocaml-fsrs
  yojson
  sqlite3
  re
  uucp
  uunf))
