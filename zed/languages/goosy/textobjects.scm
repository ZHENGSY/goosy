(function_declaration
  body: (block) @function.inside) @function.around

(extern_member) @function.around

(struct_declaration
  body: (field_declaration_list) @class.inside) @class.around

(enum_declaration) @class.around

(line_comment)+ @comment.around
(block_comment) @comment.around

(capability_declaration
  interface: (capability_interface) @class.inside) @class.around

(capability_operation) @function.around

(provide_statement
  body: (block) @function.inside) @function.around
