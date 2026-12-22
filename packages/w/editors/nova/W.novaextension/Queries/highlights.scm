["fn" "struct" "enum" "flags" "global" "const" "let" "region" "bytes" "strings"] @keyword.construct
"export" @keyword.modifier
["if" "else" "switch" "case" "default" "for" "while" "loop" "do" "block"] @keyword.condition
["break" "continue" "return" "discard" "trap"] @keyword
(label) @identifier.label

(struct_definition name: (identifier) @identifier.type.declare)
(enum_definition name: (identifier) @identifier.type.declare)
(enum_definition "flags" (variant name: (identifier) @identifier.property.define))
(enum_definition "enum" (variant name: (identifier) @identifier.function.constructor (arguments)))
(enum_definition "enum" (variant name: (identifier) @identifier.constant "="))
(column (identifier) @identifier.property)
(field_definition name: (identifier) @identifier.property)
(parameter (identifier) @identifier.argument)
(global_declaration (binding name: (identifier) @identifier.global))
(constant name: (identifier) @identifier.constant)
(table name: (identifier) @identifier.constant)
(region name: (identifier) @identifier.constant)

((type) @identifier.type.builtin
  (#match? @identifier.type.builtin "^(u8|u16|i32|i64|ptr|void)$"))
((type) @identifier.type
  (#not-match? @identifier.type "^(u8|u16|i32|i64|ptr|void)$"))

(function_definition owner: (type) name: (identifier) @identifier.method)
(function_definition !owner name: (identifier) @identifier.function)
(call receiver: (_) name: (identifier) @identifier.method)
((call !receiver name: (identifier) @identifier.function.core)
  (#match? @identifier.function.core "^(sizeof|select|lit|wrap|extendU?|load(8|16|32|64)|store(8|16|32|64))$"))
((call !receiver name: (identifier) @identifier.function)
  (#not-match? @identifier.function "^(sizeof|select|lit|wrap|extendU?|load(8|16|32|64)|store(8|16|32|64)|[A-Z].*)$"))
((call !receiver name: (identifier) @identifier.type)
  (#match? @identifier.type "^[A-Z]"))

((variable (identifier) @keyword.self) (#eq? @keyword.self "self"))
((variable (identifier) @identifier.namespace) (#eq? @identifier.namespace "memory"))
((variable (identifier) @identifier.constant)
  (#match? @identifier.constant "^([A-Z][A-Z0-9_]+|heap_base)$"))
((variable (identifier) @identifier.type)
  (#match? @identifier.type "^[A-Z][a-z]"))
((member name: (identifier) @value.symbol)
  (#match? @value.symbol "^[A-Z]"))
((member name: (identifier) @identifier.property)
  (#not-match? @identifier.property "^[A-Z]"))

(number) @value.number.integer
[(string) (character)] @string
(escape) @string.escape
["(" ")" "{" "}" "[" "]"] @bracket
["." "," ";" ":"] @operator.delimiter
[
  "->" "@" "?" "!" "~" "+" "-" "*" "/" "/u" "%" "%u" "++" "--"
  "==" "!=" ">" "<" ">=" "<=" ">u" "<u" ">=u" "<=u" "&&" "||" "&" "|" "^"
  "<<" ">>" ">>>" "=" "+=" "-=" "*=" "/=" "%=" "/u=" "%u=" "&=" "|=" "^=" "<<=" ">>=" ">>>="
] @operator
