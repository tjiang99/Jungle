#!/bin/zsh
# Run on the disposable bibliography exports emitted by the opt-in public test suite.
set -eu
fixture_dir=${1:?Supply the test suite’s bibliography output directory}
output_dir=$(mktemp -d)
cp "$fixture_dir/generated.bib" "$fixture_dir/authoritative.bib" "$output_dir"
cat > "$output_dir/verify.tex" <<'TEX'
\documentclass{article}
\begin{document}
\nocite{*}
\bibliographystyle{plain}
\bibliography{generated,authoritative}
\end{document}
TEX
tectonic --keep-intermediates --keep-logs --outdir "$output_dir" "$output_dir/verify.tex"
test -s "$output_dir/verify.pdf"
test "$(grep -cF '\bibitem' "$output_dir/verify.bbl")" = 9
if grep -Ei 'warning|error' "$output_dir/verify.blg"; then exit 1; fi
print -r -- "Verified all nine exported entries in $output_dir/verify.pdf"
