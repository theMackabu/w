((function_definition (block) @subtree)
  (#set! role "function"))

[(struct_definition) (enum_definition) (table) (cases)] @subtree

([(loop_statement (block) @subtree)
  (for_statement (block) @subtree)
  (while_statement (block) @subtree)
  (if_statement (block) @subtree)]
  (#set! role "block"))
