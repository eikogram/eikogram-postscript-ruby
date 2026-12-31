# Changelog

All notable changes to the eikogram-ps gem will be documented in this file.

## [0.2.9] — 2026-12-31

### Changed

* Depend on `lens_core` `~> 0.1` (the embedded conformance lens' diagnostics
  library) and require Ruby >= 3.1.0, matching the other folded lens gems.

## [0.2.8] — 2026-12-31

### Fixed

* The main-Ractor check no longer calls `Ractor.main?`, which only exists from
  Ruby 3.4, so `validate` and the rest of the library run on Ruby 3.3 again.

### Changed

* Repository and guide references point at the renamed `eikogram-ps`
  repositories, and the vendored grammar is synced to `eikogram-ps-parg`
  (postscript.json regenerated; comments end at CR or LF as in the Ruby lexer).
* `Serializer` now writes a top-level unknown operator as its keyword instead
  of the comment `% unhandled operator: <name>`, so parse→serialize no longer
  drops unmodeled operators and round-trips are stable (output change).

### Added

* `Eikogram::Ps::Model::Program#unknown_operators` — operators outside the
  modeled vocabulary, kept as data with corpus counts (#49).
* Level 2/3 vocabulary expansion; modeled coverage is now reported per
  level (#48).
* Typed `setcolorspace` / `setcolor` and a `ColorSpace` model (#55), and
  restored `shfill` with verified color operator operand contracts (#56).
* PostScript font inventory: `findfont` references versus embedded font
  resources (#58).
* `Program#dsc_comments` — ordered DSC comments with body positions (#60).
* `data/coverage.yml` — machine-readable operator coverage counters per gem
  version, checked for staleness in the specs
  (`rake vocabulary:coverage`).
* Typed Level 2 rect painting operators `rectfill`, `rectstroke` and
  `rectclip` (#64).
* `DeviceN` attributes (NChannel) in `ColorSpace` with a conversion-policy
  classification (#71).
* Canonical serialization rules (`docs/`) and byte-stability specs (#72).
* Typed Level 2/3 graphics-state and path operators: `clipsave`,
  `cliprestore`, `setstrokeadjust`, `setoverprint`, `setsmoothness`,
  `gstate`, `setgstate`, `currentgstate`, `arct`, `setbbox`, `uappend`,
  `upath` and `ucache`. Modeled operators rise from 127 to 140.
* Context architecture for Ractor safety: the operator catalogue, the
  vocabulary table and the packaged data constants are GLOBAL READ-ONLY
  (deep-frozen, shared with every Ractor), and per-Ractor state lives in
  `Eikogram::Ps.context` (#74).
* The PostScript conformance lens is embedded in this gem as
  `Eikogram::Ps::Conform`, with `Eikogram::Ps.validate` and
  the new `Eikogram::Ps.validate_file` as its entry points; the lens
  runs on the existing `Eikogram::Ps::Validation` engine and
  `lens_core` is now a runtime dependency. The retired standalone
  eikogram-postscript-conform gem's profile measurements move here as
  `data/conformance_metrics.json` (`rake conformance:metrics`), pinned by
  spec.

### Tests

* Fuzz coverage extended from the lexer to the parser and DSC, with nesting
  bounds (#59).
* Seeded lexer fuzz coverage for strings, escapes, hex literals and comments
  (#46).
* Serializer round-trip tests for nested composites (#50).

## [0.2.7] — 2026-12-31

### Changed

* The gem is renamed from `eikogram-postscript` to `eikogram-ps`: the module
  is `Eikogram::Ps`, the require path is `eikogram/ps`, the executable is
  `eikogram-ps`, and the repository is `eikogram/eikogram-ps-ruby`. The
  conformance lens reports its producer as `eikogram-ps`.

### Fixed

* The CLI writes serialized PostScript as bytes in every locale, so UTF-8
  DSC comments are no longer rejected under the C locale (#118).
* Programs that embed a CFF font with real (binary) data are preserved through
  parsing and serialization: both engines keep the counted binary data after
  `/FontSetInit /ProcSet findresource begin /Name n StartData` (#125).
* Level 2 ASCII85 string literals `<~...~>` are decoded by the lexer instead
  of being rejected (#126).

## [0.2.2] — 2026-11-23

### Added

* `Eikogram::Ps.validate` — one `LensCore::Report` covering grammar, language
  level and vocabulary checks (#35, #38), with `Diagnostic` / `Report` value
  types (#30), LensCore citations for profiles and vocabulary entries (#31),
  and grammar diagnostics on both the Ruby (#32) and native PARG (#34) paths.
* `Eikogram::Ps.level_violations` — level checks against the PostScript
  Language Guide operator pages, with `%%LanguageLevel` as the default level
  (#21, #23, #25), and a Level 3 operator end to end as plan acceptance (#24).
* `Eikogram::Ps::Model::Vocabulary` and `Operator.language_level`, with
  `data/guide_operators.yml` generated from the Guide (#16, #18, #20) and
  `data/operator_overrides.yml` for what the Guide lacks (#14); the generated
  data is checked in CI (#19).
* Opt-in native tokenization: `Source.parse(source, engine: :native)` (#11),
  with the PostScript PARG grammar vendored under `grammars/` and checked in
  CI (#8).
* `docs/operators.adoc` — operator inventory document (#22), closed out with a
  status table and Guide-gap links (#29).
* Benchmark on the postsvg corpus (#15).

### Fixed

* Lexer raises on a `)` outside a string literal (#10), decides the six Guide
  deviations and rejects the syntax errors.
* Delimiter source positions fixed in `Lexer` and `NativeLexer` together
  (#36).
* `AstBuilder` keeps dictionaries and all array elements.

## [0.2.1] — 2026-10-16

### Added

* `operand_values` on operand-bearing operators: operators expose their own
  operands in emission order, so consumers that build PS source from records
  (postsvg's SVG to PS translation) can splice operand literals ahead of the
  keyword the way the parser-path AST does. Parse/serialize round-trips are
  unaffected.

## [0.2.0] — 2026-07-28

### Added

* Thor-based CLI: `eikogram-ps parse`, `serialize`, `tokenize`, `version`.
* Top-level convenience API: `Eikogram::Ps.parse`, `Eikogram::Ps.serialize`,
  `Eikogram::Ps.tokenize`.
* One spec file per operator category (13 files) covering `from_operands`
  arity, stack ordering and value semantics.
* Round-trip property spec covering 6 representative PS programs.
* `consumes` / `produces` declarations on all Boolean operators and
  `Transformations::Matrix`.
* GitHub Actions workflows: `rake.yml` (CI) and `release.yml` (trusted
  publishing).

### Fixed

* Serializer appended `showpage` even when the program body already contained
  one, accumulating duplicates on each round-trip.
* Serializer doubled the literal count on each round-trip: the per-operator
  emitters inlined operands while the parser also emitted them as standalone
  statements. Operators now emit only their keyword.
* Serializer omitted `HiResBoundingBox` even when the header carried it.

## [0.1.0] — 2026-07-27

### Added — initial release

**0.1.0 — initial release.**

The eikogram-ps gem is extracted from postsvg 0.3.0 as a standalone,
pure-Ruby PostScript (PS) / EPS parser, typed domain model, and
serializer. Independently reusable for any tool that needs to read,
write, or transform PostScript source.

* `Eikogram::Ps::Source::Lexer` — comment-aware state-machine lexer
  (preserves `%` chars inside string literals, which the legacy
  postsvg Tokenizer's `gsub`-based comment stripping corrupted).
* `Eikogram::Ps::Source::AstBuilder` — tokens → `Model::Program` with
  per-operator `consumes` / `produces` stack-arity tracking so
  chained operators parse cleanly.
* `Eikogram::Ps::Source::OperandStack` — permissive pop (returns
  `Computed` sentinel on underflow) so procedure bodies parse
  without runtime context.
* `Eikogram::Ps::Model::*` — typed PS records: `Program`,
  `Literals::*` (Number, Name, StringLiteral, HexLiteral,
  ArrayLiteral, Procedure, Dictionary), `Operators::*` (120 PS
  operators across 13 PLRM chapters).
* `Eikogram::Ps::Serializer` — `Model::Program` → PS / EPS source
  text with DSC-conformant header (BoundingBox, HiResBoundingBox,
  LanguageLevel, EPSF-3.0 marker). Idempotent round-trip
  (serialize(parse(serialize(parse(x)))) == serialize(parse(x))).
* `Eikogram::Ps::Matrix`, `Eikogram::Ps::Color`,
  `Eikogram::Ps::FormatNumber` — general-purpose value types
  (2D affine transforms, RGB/Gray/CMYK value object, PS-safe
  float formatting).
* `Eikogram::Ps::Error` hierarchy — typed errors for every failure
  mode (ParseError, LexError, SyntaxError, StackUnderflowError,
  UndefinedOperatorError, RecursionLimitError, etc.) plus
  control-flow signals (ExitSignal, QuitSignal).

### Architecture

Mirrors the `emf`/`emfsvg` split: a separate gem owns format
parsing/model/serializer; the consumer gem (postsvg) depends on it
and adds the rendering/conversion layer. This unlocks:

* Independent reuse (PS validators, formatters, future PS↔PDF).
* Single-responsibility per gem.
* Clean dependency direction (postsvg depends on eikogram-ps, never
  the other way).

### Code quality

- Pure Ruby autoload (no `require_relative` in lib/).
- No `respond_to?` for type checks, no `instance_variable_set/get`.
- No `send` to private methods.
- `# frozen_string_literal: true` on every `.rb` file.
- Round-trip property spec covering 6 representative PS programs
  (added in 0.2.0; it caught two serializer bugs).

### Backwards compatibility

postsvg's BC aliases (`Postsvg::Source = Eikogram::Ps::Source`,
`Postsvg::Matrix = Eikogram::Ps::Matrix`, etc.) continue to expose
the PS-side constants under the `Postsvg::*` namespace for
existing user code.
