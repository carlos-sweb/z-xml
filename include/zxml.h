#ifndef ZXML_H
#define ZXML_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ZXmlDocument ZXmlDocument;
typedef struct ZXmlNode ZXmlNode;

typedef struct {
    const char *ptr;
    size_t len;
} zxml_str_t;

typedef enum {
    ZXML_NODE_ELEMENT = 0,
    ZXML_NODE_TEXT    = 1,
    ZXML_NODE_CDATA   = 2,
    ZXML_NODE_COMMENT = 3,
    ZXML_NODE_PI      = 4
} zxml_node_kind_t;

#define ZXML_NODE_INVALID ((uint32_t)0xFFFFFFFFu)

/* Stable C-ABI v1 error codes (returned by zxml_last_error_code / zxml_error_info_t.code) */
#define ZXML_ERR_OK                              0u
#define ZXML_ERR_INPUT_TOO_LARGE                 1u
#define ZXML_ERR_INVALID_UTF8                    2u
#define ZXML_ERR_INVALID_XML_CHAR                3u
#define ZXML_ERR_UNEXPECTED_EOF                  4u
#define ZXML_ERR_UNEXPECTED_TOKEN                5u
#define ZXML_ERR_INVALID_XML_DECL                6u
#define ZXML_ERR_INVALID_NAME                    7u
#define ZXML_ERR_INVALID_COMMENT                 8u
#define ZXML_ERR_INVALID_PI                      9u
#define ZXML_ERR_INVALID_CDATA                   10u
#define ZXML_ERR_INVALID_DOCTYPE                 11u
#define ZXML_ERR_INVALID_ENTITY_REF              12u
#define ZXML_ERR_INVALID_CHAR_REF                13u
#define ZXML_ERR_DUPLICATE_ATTRIBUTE             14u
#define ZXML_ERR_MISMATCHED_TAG                  15u
#define ZXML_ERR_ILLEGAL_CDATA_END_IN_TEXT       16u
#define ZXML_ERR_UNESCAPED_LESS_THAN_IN_ATTR     17u
#define ZXML_ERR_MISSING_ROOT_ELEMENT            18u
#define ZXML_ERR_TRAILING_CONTENT                19u
#define ZXML_ERR_DEPTH_LIMIT_EXCEEDED            20u
#define ZXML_ERR_NODE_LIMIT_EXCEEDED             21u
#define ZXML_ERR_ENTITY_EXPANSION_LIMIT_EXCEEDED 22u
#define ZXML_ERR_RECURSIVE_ENTITY                23u
#define ZXML_ERR_OUT_OF_MEMORY                   24u
#define ZXML_ERR_INVALID_ARGUMENT                25u

/* Thread-local diagnostic information populated on parse/validate/stringify failure.
 * Lifetime: `name` points to static read-only storage; `message` points to an internal
 * thread-local buffer valid ONLY until the next zxml_* call on the same thread.
 * Callers MUST NOT pass `name` or `message` to free().
 * Location note: per W3C XML 1.0 §2.11, `\r\n`/`\r` line breaks are normalized to `\n`
 * and UTF-16 inputs are transcoded to UTF-8 prior to parsing; `line` and `column` match
 * the original document lines, whereas `offset` is the 0-based byte offset in the
 * normalized UTF-8 buffer. */
typedef struct {
    uint32_t code;       /* 0 = ZXML_ERR_OK, 1..25 = ZXML_ERR_* */
    const char *name;    /* Stable SCREAMING_SNAKE_CASE code, e.g. "MISMATCHED_TAG" */
    const char *message; /* Human-readable message (thread-local, do NOT free) */
    size_t offset;       /* 0-based byte offset in normalized UTF-8 buffer (0 if N/A) */
    uint32_t line;       /* 1-based line number (0 if N/A) */
    uint32_t column;     /* 1-based column number (0 if N/A) */
} zxml_error_info_t;

uint32_t zxml_abi_version(void);
const char *zxml_version(void);

/* Thread-local error diagnostics (cleared on every parse/validate/stringify call).
 * `zxml_last_error_message()` points to an internal thread-local buffer valid ONLY
 * until the next zxml_* call on the same thread; callers MUST NOT free() it. */
uint32_t zxml_last_error_code(void);
const char *zxml_error_name(uint32_t code);
const char *zxml_last_error_message(void);
/* Populates `out` and returns true if the last call failed; returns false if OK or out == NULL. */
bool zxml_last_error_info(zxml_error_info_t *out);

/* Validates W3C XML 1.0 well-formedness. Clears thread-local error state on entry and
 * populates it if validation fails (returning false). */
bool zxml_validate(const char *input, size_t input_len);

ZXmlDocument *zxml_parse(const char *input, size_t input_len);
void zxml_free(ZXmlDocument *doc);

/* Returns {NULL, 0} if doc is NULL or serialization/allocation fails.
 * Free owned result with zxml_string_free(). */
zxml_str_t zxml_stringify(const ZXmlDocument *doc, size_t indent_spaces, bool include_decl);
void zxml_string_free(zxml_str_t s);

const ZXmlNode *zxml_doc_root(const ZXmlDocument *doc);
/* Returns one of zxml_node_kind_t, or ZXML_NODE_INVALID if node is NULL. */
uint32_t zxml_node_kind(const ZXmlNode *node);
/* All node/attribute slices are BORROWED until zxml_free(doc).
 * Returns {NULL, 0} when node is NULL, index is out of range, or attribute is absent;
 * returns non-NULL ptr with len == 0 for valid empty values (e.g. attr=""). */
zxml_str_t zxml_node_name(const ZXmlNode *node);
zxml_str_t zxml_node_data(const ZXmlNode *node);
size_t zxml_node_attr_count(const ZXmlNode *node);
zxml_str_t zxml_node_attr_name(const ZXmlNode *node, size_t index);
zxml_str_t zxml_node_attr_value(const ZXmlNode *node, size_t index);
zxml_str_t zxml_node_attr_get(const ZXmlNode *node, const char *name, size_t name_len);
size_t zxml_node_child_count(const ZXmlNode *node);
const ZXmlNode *zxml_node_child_at(const ZXmlNode *node, size_t index);

#ifdef __cplusplus
}
#endif

#endif /* ZXML_H */
