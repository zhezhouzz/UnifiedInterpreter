set -eu

cd "$(dirname "$0")/.."
root=$PWD
export TMPDIR="$root/_build/scratch"
build="$root/_build/synthesis"
mkdir -p "$TMPDIR" "$build"
cp rocq/_CoqProject "$build/"
while IFS= read -r path; do
  case "$path" in
    *.v)
      mkdir -p "$build/$(dirname "$path")"
      cp "rocq/$path" "$build/$path"
      ;;
  esac
done < rocq/_CoqProject

export MAKEFLAGS="-j${JOBS:-4}"
rocq --version
ocamlopt -version
dune --version
(
  cd "$build"
  rocq makefile -f _CoqProject -o Makefile
  make -s -f Makefile CoreLanguage/Synthesis/Audit.vo CoreLanguage/Synthesis/Extract.vo
  rocqchk -silent -Q . UnifiedInterpreter \
    UnifiedInterpreter.CoreLanguage.Synthesis.Audit \
    UnifiedInterpreter.CoreLanguage.Synthesis.Extract
  rocq compile -q -Q . UnifiedInterpreter CoreLanguage/Synthesis/Audit.v >assumptions.log 2>&1
  printed=$(grep -c '^Print Assumptions ' CoreLanguage/Synthesis/Audit.v)
  closed=$(grep -c '^Closed under the global context$' assumptions.log)
  test "$printed" -gt 0
  test "$closed" -eq "$printed"
  test "$(wc -l <assumptions.log)" -eq "$closed"
  printf 'rocqchk succeeded, %s closed declarations\n' "$closed"
)
dune build @all
cmp "$build/Extraction/axiom_handlers.ml" _build/default/extracted/axiom_handlers.ml
cmp "$build/Extraction/axiom_handlers.mli" _build/default/extracted/axiom_handlers.mli
dune runtest test --force
dune exec synthesis/compare_mealy.exe >"$build/mealy.json"
python3 scripts/check_mealy.py "$build/mealy.json"
dune exec synthesis/compressed.exe -- export >"$build/compressed.json"
python3 scripts/synthesize_messages.py "$build/compressed.json" >"$build/guides.json"
dune exec synthesis/compressed.exe -- verify "$build/guides.json"
dune exec synthesis/check_tables.exe >"$build/tables.json"
python3 scripts/check_query_tables.py "$build/tables.json"
