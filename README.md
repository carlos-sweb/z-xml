# z-xml

Pure-Zig 0.17 **W3C XML 1.0 (Fifth Edition)** ([w3.org/TR/REC-xml](https://www.w3.org/TR/REC-xml/)) non-validating well-formedness parser, Arena AST, serializer, and zero-libc C-ABI v1 library (`libzxml`).

## Features
- 100% pure Zig 0.17, zero external C dependencies, zero-libc static musl compatible.
- Strict W3C XML 1.0 Fifth Edition well-formedness: XMLDecl, strict Unicode `Char`/`NameStartChar`/`NameChar`, UTF-8 & UTF-16 BOM decoding, elements, duplicate attribute rejection, attribute-value normalization (§3.3.3), CDATA, comments, Processing Instructions, `<!DOCTYPE>` internal subset with `<!ENTITY>` expansion and **Billion Laughs protection**.
- Validated against the official W3C XML Conformance Test Suite (`xmltest` + `oasis`).
- Stable C-ABI v1 (`include/zxml.h`) with 14 precompiled targets (9 static + 5 dynamic).

## Quick Start

```bash
zig build test
zig build test-spec
```
