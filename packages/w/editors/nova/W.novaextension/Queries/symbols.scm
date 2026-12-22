((source_file (function_definition !owner name: (identifier) @name) @subtree)
  (#set! role "function"))

((function_definition owner: (type) name: (identifier) @name) @subtree
  (#set! role "method"))

((struct_definition (function_definition name: (identifier) @name) @subtree)
  (#set! role "method"))

((struct_definition name: (identifier) @name) @subtree
  (#set! role "struct"))

((field_definition name: (identifier) @name) @subtree
  (#set! role "property"))

((enum_definition name: (identifier) @name) @subtree
  (#set! role "enum"))

((variant name: (identifier) @name) @subtree
  (#set! role "constant"))

((global_declaration (binding name: (identifier) @name) @subtree)
  (#set! role "variable"))

([(constant name: (identifier) @name)
  (region name: (identifier) @name)
  (table name: (identifier) @name)] @subtree
  (#set! role "constant"))
