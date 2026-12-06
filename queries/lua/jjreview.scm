(function_declaration name: (identifier) @name)
(function_declaration name: (dot_index_expression field: (identifier) @name))
(function_declaration name: (method_index_expression method: (identifier) @name))
(assignment_statement
  (variable_list . (identifier) @name .)
  (expression_list . (function_definition) .))
(assignment_statement
  (variable_list . (dot_index_expression field: (identifier) @name) .)
  (expression_list . (function_definition) .))
