#include "zxml.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(cond)                                                               \
    do {                                                                          \
        if (!(cond)) {                                                            \
            fprintf(stderr, "CHECK failed at %s:%d: %s\n", __FILE__, __LINE__, #cond); \
            abort();                                                              \
        }                                                                         \
    } while (0)

static int contains_sub(zxml_str_t hay, const char *needle) {
    size_t nlen = strlen(needle);
    if (hay.ptr == NULL || nlen == 0 || hay.len < nlen) return 0;
    for (size_t i = 0; i + nlen <= hay.len; ++i) {
        if (memcmp(hay.ptr + i, needle, nlen) == 0) return 1;
    }
    return 0;
}

int main(void) {
    CHECK(zxml_abi_version() == 1);
    printf("z-xml C-ABI v%u (%s)\n", zxml_abi_version(), zxml_version());

    const char *xml = "<?xml version=\"1.0\"?><!-- top --><note id=\"1\" empty=\"\"><to>Zig</to></note><!-- end -->";
    ZXmlDocument *doc = zxml_parse(xml, strlen(xml));
    CHECK(doc != NULL);

    const ZXmlNode *root = zxml_doc_root(doc);
    CHECK(root != NULL && zxml_node_kind(root) == ZXML_NODE_ELEMENT);
    zxml_str_t rname = zxml_node_name(root);
    CHECK(rname.ptr != NULL && rname.len == 4 && memcmp(rname.ptr, "note", 4) == 0);
    CHECK(zxml_node_attr_count(root) == 2);

    zxml_str_t aval = zxml_node_attr_value(root, 0);
    CHECK(aval.ptr != NULL && aval.len == 1 && aval.ptr[0] == '1');

    /* Empty attribute value: non-NULL ptr with len == 0 */
    zxml_str_t eval = zxml_node_attr_value(root, 1);
    CHECK(eval.ptr != NULL && eval.len == 0);

    /* OOB / NULL attribute queries must return {NULL, 0} */
    zxml_str_t oob_val = zxml_node_attr_value(root, 99);
    CHECK(oob_val.ptr == NULL && oob_val.len == 0);
    zxml_str_t oob_name = zxml_node_attr_name(root, 99);
    CHECK(oob_name.ptr == NULL && oob_name.len == 0);

    /* Attribute lookup by name: zxml_node_attr_get */
    zxml_str_t g_id = zxml_node_attr_get(root, "id", 2);
    CHECK(g_id.ptr != NULL && g_id.len == 1 && g_id.ptr[0] == '1');
    zxml_str_t g_empty = zxml_node_attr_get(root, "empty", 5);
    CHECK(g_empty.ptr != NULL && g_empty.len == 0);
    zxml_str_t g_miss = zxml_node_attr_get(root, "missing", 7);
    CHECK(g_miss.ptr == NULL && g_miss.len == 0);
    CHECK(zxml_node_attr_get(root, NULL, 5).ptr == NULL);
    CHECK(zxml_node_attr_get(NULL, "id", 2).ptr == NULL);

    /* NULL node sentinels */
    CHECK(zxml_node_kind(NULL) == ZXML_NODE_INVALID);
    CHECK(zxml_node_name(NULL).ptr == NULL);
    CHECK(zxml_node_data(NULL).ptr == NULL);
    CHECK(zxml_node_attr_name(NULL, 0).ptr == NULL);
    CHECK(zxml_node_attr_value(NULL, 0).ptr == NULL);

    CHECK(zxml_node_child_count(root) == 1);
    const ZXmlNode *to = zxml_node_child_at(root, 0);
    const ZXmlNode *txt = zxml_node_child_at(to, 0);
    CHECK(zxml_node_kind(txt) == ZXML_NODE_TEXT);
    zxml_str_t tdata = zxml_node_data(txt);
    CHECK(tdata.ptr != NULL && tdata.len == 3 && memcmp(tdata.ptr, "Zig", 3) == 0);

    zxml_str_t out = zxml_stringify(doc, 0, true);
    CHECK(out.ptr != NULL && out.len > 0);
    CHECK(contains_sub(out, "<!-- top -->"));
    CHECK(contains_sub(out, "<!-- end -->"));
    zxml_string_free(out);

    /* zxml_stringify(NULL, ...) must return {NULL, 0} */
    zxml_str_t null_out = zxml_stringify(NULL, 2, false);
    CHECK(null_out.ptr == NULL && null_out.len == 0);
    zxml_string_free(null_out);

    /* Huge indent_spaces must clamp safely without overflow */
    zxml_str_t clamped = zxml_stringify(doc, 999999, false);
    CHECK(clamped.ptr != NULL && clamped.len > 0);
    zxml_string_free(clamped);
    zxml_free(doc);

    /* Malformed XML populates thread-local diagnostic (with CRLF line/col accuracy) */
    const char *bad = "<root>\r\n  <a>\r\n  </b>\r\n</root>";
    CHECK(zxml_parse(bad, strlen(bad)) == NULL);
    CHECK(zxml_last_error_code() == ZXML_ERR_MISMATCHED_TAG);
    CHECK(strcmp(zxml_error_name(ZXML_ERR_MISMATCHED_TAG), "MISMATCHED_TAG") == 0);
    CHECK(strstr(zxml_last_error_message(), "MISMATCHED_TAG") != NULL);

    zxml_error_info_t info;
    CHECK(zxml_last_error_info(&info) == true);
    CHECK(info.code == ZXML_ERR_MISMATCHED_TAG);
    CHECK(strcmp(info.name, "MISMATCHED_TAG") == 0);
    CHECK(info.line == 3);
    CHECK(info.column >= 3);
    CHECK(info.offset >= 15 && info.offset <= 19);
    CHECK(zxml_last_error_info(NULL) == false);

    /* zxml_validate clears last_err on valid XML and populates it on invalid XML */
    CHECK(zxml_validate("<ok/>", 5) == true);
    CHECK(zxml_last_error_code() == ZXML_ERR_OK);
    CHECK(zxml_last_error_info(&info) == false);
    CHECK(strcmp(zxml_last_error_message(), "") == 0);

    const char *dup = "<a x=\"1\" x=\"2\"/>";
    CHECK(zxml_validate(dup, strlen(dup)) == false);
    CHECK(zxml_last_error_code() == ZXML_ERR_DUPLICATE_ATTRIBUTE);
    CHECK(zxml_last_error_info(&info) == true);
    CHECK(strcmp(info.name, "DUPLICATE_ATTRIBUTE") == 0);
    CHECK(info.line == 1);

    /* FFI boundary NULL checks set INVALID_ARGUMENT */
    CHECK(zxml_parse(NULL, 10) == NULL);
    CHECK(zxml_last_error_code() == ZXML_ERR_INVALID_ARGUMENT);
    CHECK(zxml_validate(NULL, 5) == false);
    CHECK(zxml_last_error_code() == ZXML_ERR_INVALID_ARGUMENT);
    CHECK(zxml_stringify(NULL, 2, false).ptr == NULL);
    CHECK(zxml_last_error_code() == ZXML_ERR_INVALID_ARGUMENT);

    zxml_str_t bad_str = { NULL, 10 };
    zxml_string_free(bad_str);

    printf("z-xml C-ABI assertions OK!\n");
    return 0;
}
