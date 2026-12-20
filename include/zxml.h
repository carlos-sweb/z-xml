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

uint32_t zxml_abi_version(void);
const char *zxml_version(void);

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
