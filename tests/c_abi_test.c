#include "zxml.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

int main(void) {
    assert(zxml_abi_version() == 1);
    printf("z-xml C-ABI v%u (%s)\n", zxml_abi_version(), zxml_version());

    const char *xml = "<?xml version=\"1.0\"?><note id=\"1\"><to>Zig</to></note>";
    ZXmlDocument *doc = zxml_parse(xml, strlen(xml));
    assert(doc != NULL);

    const ZXmlNode *root = zxml_doc_root(doc);
    assert(root != NULL && zxml_node_kind(root) == ZXML_NODE_ELEMENT);
    zxml_str_t rname = zxml_node_name(root);
    assert(rname.len == 4 && memcmp(rname.ptr, "note", 4) == 0);
    assert(zxml_node_attr_count(root) == 1);

    zxml_str_t aval = zxml_node_attr_value(root, 0);
    assert(aval.len == 1 && aval.ptr[0] == '1');

    assert(zxml_node_child_count(root) == 1);
    const ZXmlNode *to = zxml_node_child_at(root, 0);
    const ZXmlNode *txt = zxml_node_child_at(to, 0);
    assert(zxml_node_kind(txt) == ZXML_NODE_TEXT);
    zxml_str_t tdata = zxml_node_data(txt);
    assert(tdata.len == 3 && memcmp(tdata.ptr, "Zig", 3) == 0);

    zxml_str_t out = zxml_stringify(doc, 0, true);
    assert(out.len > 0);
    zxml_string_free(out);

    /* Huge indent_spaces must clamp safely without overflow */
    zxml_str_t clamped = zxml_stringify(doc, 999999, false);
    assert(clamped.len > 0);
    zxml_string_free(clamped);
    zxml_free(doc);

    /* Malformed XML and FFI boundary NULL checks */
    const char *bad = "<a><b></a></b>";
    assert(zxml_parse(bad, strlen(bad)) == NULL);
    assert(zxml_parse(NULL, 10) == NULL);
    zxml_str_t null_str = { NULL, 10 };
    zxml_string_free(null_str);

    printf("z-xml C-ABI assertions OK!\n");
    return 0;
}
