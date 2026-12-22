const commaList = rule => seq(rule, repeat(seq(',', rule)), optional(','));
const parens = rule => seq('(', rule, ')');

const operators = [
  ['||'], ['&&'], ['|'], ['^'], ['&'], ['==', '!='],
  ['<', '<=', '>', '>=', '<u', '<=u', '>u', '>=u'],
  ['<<', '>>', '>>>'], ['+', '-'], ['*', '/', '%', '/u', '%u']
];

module.exports = grammar({
  name: 'w',
  word: $ => $.identifier,

  rules: {
    source_file: $ => repeat(choice(
      $.function_definition, $.struct_definition, $.enum_definition,
      $.global_declaration, $.constant_declaration, $.table, $.region
    )),

    function_definition: $ => seq(
      optional('export'), 'fn',
      optional(seq(field('owner', $.type), '.')),
      field('name', $.identifier),
      parens(optional(commaList($.parameter))),
      optional(seq('->', $.type)),
      choice($.block, seq('=', $._expression, optional(';')))
    ),

    parameter: $ => seq($.identifier, ':', $.type),
    type: $ => $.identifier,

    struct_definition: $ => seq(
      'struct', field('name', $.identifier), '{',
      repeat(choice($.function_definition, $.field_definition)), '}'
    ),

    field_definition: $ => seq(
      field('name', choice($.identifier, alias('fn', $.identifier))),
      ':', $.type, optional(choice(',', ';'))
    ),

    enum_definition: $ => seq(
      choice('enum', 'flags'), optional(field('name', $.identifier)),
      optional(parens(commaList($.column))),
      '{', repeat(seq($.variant, optional(','))), '}'
    ),

    column: $ => seq(choice('strings', 'bytes'), $.identifier),
    variant: $ => seq(
      field('name', $.identifier),
      optional(seq('=', $._expression)), optional($.arguments)
    ),

    global_declaration: $ => seq('global', commaList($.binding), optional(';')),
    constant_declaration: $ => seq('const', commaList($.constant), optional(';')),
    constant: $ => seq(field('name', $.identifier), '=', $._expression),
    binding: $ => seq(
      field('name', $.identifier),
      choice(seq(':', $.type, optional(seq('=', $._expression))), seq('=', $._expression))
    ),

    region: $ => seq('region', field('name', $.identifier), '[', $._expression, ']', optional(';')),
    table: $ => seq(
      choice('bytes', 'strings'), field('name', $.identifier), '[', $._expression, ']',
      '{', optional(commaList($.entry)), '}'
    ),
    entry: $ => seq($._expression, ':', $._expression),

    block: $ => seq('{', repeat($._statement), '}'),
    _statement: $ => choice(
      $.if_statement, $.for_statement, $.while_statement, $.switch_statement, $.loop_statement,
      seq(choice($.let_statement, $.jump, $.return_statement, 'trap', seq('discard', $._expression),
        $.assignment, $.update, $.call), optional(';'))
    ),

    if_statement: $ => prec.right(seq(
      'if', parens($._expression), $._body, optional(seq('else', $._body))
    )),
    _body: $ => choice($.block, $._statement),
    while_statement: $ => seq('while', parens($._expression), $._body),
    for_statement: $ => seq(
      'for', '(', optional(choice($.let_statement, $._action)), ';',
      optional($._expression), ';', optional($._action), ')', $._body
    ),
    _action: $ => choice($.assignment, $.update, $.call),
    loop_statement: $ => seq(choice('loop', 'block', 'do'), optional($.label), $.block),
    jump: $ => prec.right(seq(choice('break', 'continue'), optional($.label))),
    label: $ => $.identifier,
    return_statement: $ => prec.right(seq('return', optional($._expression))),
    switch_statement: $ => seq('switch', parens($._expression), $.cases),
    cases: $ => seq('{', repeat($.case), optional(seq('default', ':', repeat($._statement))), '}'),
    case: $ => seq('case', commaList($._expression), ':', repeat($._statement)),

    let_statement: $ => seq('let', $.binding, repeat(seq(',', $.binding))),
    assignment: $ => seq(
      choice($.variable, $.member),
      choice('=', '+=', '-=', '*=', '/=', '%=', '/u=', '%u=', '>>=', '>>>=', '<<=', '&=', '|=', '^='),
      $._expression
    ),
    update: $ => choice(
      seq(choice('++', '--'), choice($.variable, $.member)),
      seq(choice($.variable, $.member), choice('++', '--'))
    ),

    _expression: $ => prec(1, choice(
      $.variable, $.number, $.string, $.character, $.call, $.member, $.unary,
      $.binary, $.conditional, parens($._expression)
    )),
    variable: $ => seq(optional('@'), $.identifier),
    unary: $ => prec(13, seq(choice('!', '~', '+', '-'), $._expression)),
    binary: $ => choice(...operators.map((ops, index) =>
      prec.left(index + 2, seq($._expression, ops.length === 1 ? ops[0] : choice(...ops), $._expression))
    )),
    conditional: $ => prec.right(1, seq($._expression, '?', $._expression, ':', $._expression)),
    call: $ => prec(15, seq(
      optional(seq(field('receiver', $._expression), '.')),
      field('name', $.identifier), $.arguments
    )),
    arguments: $ => parens(optional(commaList($._expression))),
    member: $ => prec(14, seq(
      field('receiver', $._expression), '.', field('name', $.identifier)
    )),

    identifier: () => /[a-zA-Z_]\w*/,
    number: () => /(?:0x[0-9a-fA-F]+|[0-9]+)n?/,
    escape: () => token.immediate(/\\(u[0-9a-fA-F]{4}|.)/),
    string: $ => seq('"', repeat(choice(token.immediate(/[^"\\\n]+/), $.escape)), token.immediate('"')),
    character: $ => seq("'", choice(token.immediate(/[^'\\\n]/), $.escape), token.immediate("'"))
  }
});
