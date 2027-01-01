// External scanner for the Goose grammar: block comments, which nest. An
// unterminated one runs to the end of the file, as it reads while being typed.
// Also `from` right after `return`: the keyword of `return from f` where a
// name follows it, else a variable's name, as the compiler's parser decides
// (AtReturnFrom). And Goosy's contextual `provide`: the keyword of a local
// provide block only when a `{` follows, and the keyword of a function header
// provide clause only when a capability binding name follows, so a variable
// or function named `provide` remains an identifier, as the compiler's
// AtProvide / AtProvideHeader decide.

#include "tree_sitter/parser.h"

#include <wctype.h>

enum TokenType {
    BLOCK_COMMENT,
    RETURN_FROM,
    FROM_NAME,
    PROVIDE_KW,
    PROVIDE_HEADER_KW,
};

void* tree_sitter_goosy_external_scanner_create(void) { return NULL; }

void tree_sitter_goosy_external_scanner_destroy(void* payload) { (void)payload; }

unsigned tree_sitter_goosy_external_scanner_serialize(void* payload, char* buffer) {
    (void)payload;
    (void)buffer;
    return 0;
}

void tree_sitter_goosy_external_scanner_deserialize(void* payload, const char* buffer, unsigned length) {
    (void)payload;
    (void)buffer;
    (void)length;
}

static bool is_ident_start(int32_t c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
}

static bool is_ident_char(int32_t c) { return is_ident_start(c) || (c >= '0' && c <= '9'); }

// Whether a name follows: an identifier or `::`. `as` is a keyword, which
// `return from as i64` casts a variable `from` with.
static bool name_follows(TSLexer* lexer) {
    while (iswspace(lexer->lookahead))
        lexer->advance(lexer, false);
    if (lexer->lookahead == ':') {
        lexer->advance(lexer, false);
        return lexer->lookahead == ':';
    }
    if (!is_ident_start(lexer->lookahead))
        return false;
    unsigned len = 0;
    bool as = true;
    for (; is_ident_char(lexer->lookahead); len++) {
        as = as && len < 2 && lexer->lookahead == "as"[len];
        lexer->advance(lexer, false);
    }
    return !(as && len == 2);
}

static bool scan_from(TSLexer* lexer, const bool* valid_symbols) {
    for (const char* p = "from"; *p; p++) {
        if (lexer->lookahead != *p)
            return false;
        lexer->advance(lexer, false);
    }
    if (is_ident_char(lexer->lookahead))
        return false;
    lexer->mark_end(lexer);
    lexer->result_symbol = name_follows(lexer) ? RETURN_FROM : FROM_NAME;
    return valid_symbols[lexer->result_symbol];
}

static bool scan_provide(TSLexer* lexer, const bool* valid_symbols) {
    for (const char* p = "provide"; *p; p++) {
        if (lexer->lookahead != *p)
            return false;
        lexer->advance(lexer, false);
    }
    if (is_ident_char(lexer->lookahead))
        return false;
    lexer->mark_end(lexer);
    // The token is just `provide`; look past whitespace and comments only to
    // decide whether it is the contextual keyword (the compiler's AtProvide
    // tests the next token for `{`).
    for (;;) {
        if (iswspace(lexer->lookahead)) {
            lexer->advance(lexer, false);
            continue;
        }
        if (lexer->lookahead == '/') {
            lexer->advance(lexer, false);
            if (lexer->lookahead == '/') {
                while (!lexer->eof(lexer) && lexer->lookahead != '\n')
                    lexer->advance(lexer, false);
                continue;
            }
            if (lexer->lookahead == '*') {
                lexer->advance(lexer, false);
                unsigned depth = 1;
                while (depth > 0 && !lexer->eof(lexer)) {
                    if (lexer->lookahead == '*') {
                        lexer->advance(lexer, false);
                        if (lexer->lookahead == '/') {
                            lexer->advance(lexer, false);
                            --depth;
                        }
                    } else if (lexer->lookahead == '/') {
                        lexer->advance(lexer, false);
                        if (lexer->lookahead == '*') {
                            lexer->advance(lexer, false);
                            ++depth;
                        }
                    } else {
                        lexer->advance(lexer, false);
                    }
                }
                continue;
            }
        }
        break;
    }
    if (lexer->lookahead == '{') {
        lexer->result_symbol = PROVIDE_KW;
        return valid_symbols[PROVIDE_KW];
    }
    if (valid_symbols[PROVIDE_HEADER_KW] &&
        (is_ident_start(lexer->lookahead) || lexer->lookahead == ':')) {
        lexer->result_symbol = PROVIDE_HEADER_KW;
        return true;
    }
    return false;
}

static bool scan_block_comment(TSLexer* lexer) {
    if (lexer->lookahead != '/')
        return false;
    lexer->advance(lexer, false);
    if (lexer->lookahead != '*')
        return false;
    lexer->advance(lexer, false);

    unsigned depth = 1;
    while (depth > 0 && !lexer->eof(lexer)) {
        if (lexer->lookahead == '*') {
            lexer->advance(lexer, false);
            if (lexer->lookahead == '/') {
                lexer->advance(lexer, false);
                --depth;
            }
        } else if (lexer->lookahead == '/') {
            lexer->advance(lexer, false);
            if (lexer->lookahead == '*') {
                lexer->advance(lexer, false);
                ++depth;
            }
        } else {
            lexer->advance(lexer, false);
        }
    }

    lexer->mark_end(lexer);
    lexer->result_symbol = BLOCK_COMMENT;
    return true;
}

bool tree_sitter_goosy_external_scanner_scan(void* payload, TSLexer* lexer, const bool* valid_symbols) {
    (void)payload;
    // RETURN_FROM is valid right after `return` only; elsewhere `from` is
    // left to the grammar's own tokens.
    if (!valid_symbols[BLOCK_COMMENT] && !valid_symbols[RETURN_FROM] && !valid_symbols[PROVIDE_KW] &&
        !valid_symbols[PROVIDE_HEADER_KW])
        return false;

    while (iswspace(lexer->lookahead) || lexer->lookahead == 0xFEFF)
        lexer->advance(lexer, true);

    if (lexer->lookahead == 'f')
        return valid_symbols[RETURN_FROM] && scan_from(lexer, valid_symbols);
    if (lexer->lookahead == 'p' && (valid_symbols[PROVIDE_KW] || valid_symbols[PROVIDE_HEADER_KW]))
        return scan_provide(lexer, valid_symbols);
    return valid_symbols[BLOCK_COMMENT] && scan_block_comment(lexer);
}
