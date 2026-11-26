# Shared semantic icons for breadcrumbs and Eglot

`emacstools/my-symbol-icons.el` owns the shared Nerd Font mapping and optical
size corrections. Breadcrumb bars, their Helm picker, and Eglot echo/compact
mouse summaries use it. It adds the completion kinds from
[VS Code IntelliSense](https://code.visualstudio.com/docs/editing/intellisense#_types-of-completions),
without importing VS Code colors. The caller still chooses its face and base
size: breadcrumb syntax faces/base 0.9 and red Eglot kind icons/base 1.0.
Font metrics determine optical corrections relative to the readable function
icon; graphical rendering should be checked on the actual device.

## Complete mapping

| Kind | Glyph | Nerd Font name | Code point |
| --- | --- | --- | --- |
| `function` |  | `nf-cod-symbol_method` | U+EA8C |
| `method` |  | `nf-cod-symbol_method` | U+EA8C |
| `constructor` |  | `nf-cod-symbol_method` | U+EA8C |
| `variable` |  | `nf-cod-symbol_variable` | U+EA88 |
| `field` |  | `nf-cod-symbol_field` | U+EB5F |
| `parameter` |  | `nf-cod-symbol_parameter` | U+EA92 |
| `type-parameter` |  | `nf-cod-symbol_parameter` | U+EA92 |
| `constant` |  | `nf-cod-symbol_constant` | U+EB5D |
| `macro` |  | `nf-cod-symbol_constant` | U+EB5D |
| `class` |  | `nf-cod-symbol_class` | U+EB5B |
| `interface` |  | `nf-cod-symbol_interface` | U+EB61 |
| `struct` |  | `nf-cod-symbol_structure` | U+EA91 |
| `event` |  | `nf-cod-symbol_event` | U+EA86 |
| `operator` |  | `nf-cod-symbol_operator` | U+EB64 |
| `module` |  | `nf-cod-symbol_namespace` | U+EA8B |
| `namespace` |  | `nf-cod-symbol_namespace` | U+EA8B |
| `property` |  | `nf-cod-symbol_property` | U+EB65 |
| `enum` |  | `nf-cod-symbol_enum` | U+EA95 |
| `enum-member` |  | `nf-cod-symbol_enum_member` | U+EB5E |
| `reference` |  | `nf-cod-go_to_file` | U+EA94 |
| `keyword` |  | `nf-cod-symbol_keyword` | U+EB62 |
| `file` |  | `nf-cod-symbol_file` | U+EB60 |
| `folder` |  | `nf-cod-folder` | U+EA83 |
| `color` |  | `nf-cod-symbol_color` | U+EB5C |
| `unit` |  | `nf-cod-symbol_ruler` | U+EA96 |
| `snippet` |  | `nf-cod-symbol_snippet` | U+EB66 |
| `text` |  | `nf-cod-symbol_key` | U+EA93 |
| `key` |  | `nf-cod-symbol_key` | U+EA93 |
| `array-item` |  | `nf-cod-symbol_array` | U+EA8A |
| `branch` |  | `nf-cod-source_control` | U+EA68 |
| `statement` |  | `nf-cod-symbol_event` | U+EA86 |
| `heading` |  | `nf-cod-list_tree` | U+EB86 |
| `block` |  | `nf-cod-file_code` | U+EAE9 |
| `hint` |  | `nf-cod-type_hierarchy_sub` | U+EBBA |

Aliases: `typeParameter` → `type-parameter`, `enumMember` → `enum-member`,
`structure` → `struct`, and `attribute` → `property`. Methods, functions and
constructors share the method glyph; namespaces/modules share the namespace
glyph. Nerd Font's `go_to_file`, `folder` and `symbol_key` are the same upstream
glyphs as VS Code's `symbol-reference`, `symbol-folder` and `symbol-text` aliases.
Macro and ordinary parameter mappings are extensions of the completion table.
Glyphs require a Nerd Font and may appear as boxes in GitHub or other viewers.

## Feature-specific behavior

- Breadcrumbs distinguish tree-sitter classes, structures, enumerations and
  interfaces where their parser exposes these nodes. Class navigation still
  includes structures, enums and interfaces; existing shortcuts are unchanged.
- Namespaces now use the namespace icon, replacing the earlier class icon.
  Their format and existing namespace color stay unchanged.
- Breadcrumb property entries currently represent JSON/YAML/Elisp keys, so
  their renderer deliberately requests `key`, preserving the key glyph.
  Code-property documentation uses `property`.
- File breadcrumbs continue selecting filename/mode icons with `file_code`
  fallback, and the filename section stays disabled in the personal config.
- Branches, statements, arrays, headings, source blocks and explanatory hints
  keep their existing semantic glyph identities. No additional breadcrumb
  leaves are enabled just because the mapping contains their kind.
- Eglot recognizes explicit server kind labels, including the additional
  completion kinds. A mapping entry does not manufacture information a server
  or parser did not supply. Completion candidate lists themselves are unchanged.

## Configuration and reload

`M-x customize-group RET my/symbol-icons` exposes:

| Option | Purpose |
| --- | --- |
| `my/symbol-icon-mapping` | Shared semantic kind → Nerd Font icon name |
| `my/symbol-icon-scales` | Per-kind optical height relative to the function glyph |

The old `my/eglot-eldoc-icon-scales` variable is an alias of the shared scales.
When reloading from the older standalone variable, its per-kind values are
preserved and merged with the additional shared kinds before alias creation.
This migration is idempotent and avoids the defvaralias overwrite warning.
`my/eglot-eldoc-icon-height` remains Eglot's base size; its text fallback, red
kind face and syntax-color settings remain independent. Terminals control their
own glyph size; optical face-height corrections apply to graphical Emacs.
Both consumers read the shared mapping dynamically. After customization,
move point/refresh the breadcrumb to see new values. New installations link the
module through `install.py`, along with the other personal modules.

Reload an existing session with `M-:`:

```elisp
(progn
  (load-file "~/emacstools/my-symbol-icons.el")
  (load-file "~/emacstools/my-context-breadcrumb.el")
  (load-file "~/emacstools/my-eglot-eldoc.el"))
```

Validation: 6 shared-icon tests, 55 breadcrumb tests and 31 Eglot tests pass.
These check every VS Code kind against the installed Nerd Font library,
aliases, optical sizing, caller-owned faces, struct/enum navigation, retained
key semantics and the existing echo/mouse/breadcrumb behavior. All three
modules byte-compile with warnings treated as errors. No live GUI visual
verification was performed.
