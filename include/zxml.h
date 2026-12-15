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

uint32_t zxml_abi_version(void);
const char *zxml_version(void);

ZXmlDocument *zxml_parse(const char *input, size_t input_len);
void zxml_free(ZXmlDocument *doc);

zxml_str_t zxml_stringify(const ZXmlDocument *doc, size_t indent_spaces, bool include_decl);
void zxml_string_free(zxml_str_t s);

const ZXmlNode *zxml_doc_root(const ZXmlDocument *doc);
zxml_node_kind_t zxml_node_kind(const ZXmlNode *node);
zxml_str_t zxml_node_name(const ZXmlNode *node);
zxml_str_t zxml_node_data(const ZXmlNode *node);
size_t zxml_node_attr_count(const ZXmlNode *node);
zxml_str_t zxml_node_attr_name(const ZXmlNode *node, size_t index);
zxml_str_t zxml_node_attr_value(const ZXmlNode *node, size_t index);
size_t zxml_node_child_count(const ZXmlNode *node);
const ZXmlNode *zxml_node_child_at(const ZXmlNode *node, size_t index);

#ifdef __cplusplus
}
#endif

#endif /* ZXML_H */
