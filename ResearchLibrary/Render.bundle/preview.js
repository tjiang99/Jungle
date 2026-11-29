"use strict";
const md = window.markdownit({html:false, linkify:false, typographer:false});
md.disable(["link", "autolink", "image", "reference"]);
function escaped(s, pos) {
    let backslashes = 0;
    while (pos > 0 && s[--pos] === "\\") backslashes++;
    return backslashes % 2 === 1;
}
function endOfMath(s, end, start) {
    let pos = s.indexOf(end, start);
    while (pos >= 0 && escaped(s, pos)) pos = s.indexOf(end, pos + end.length);
    return pos;
}
md.inline.ruler.before("escape", "tex", (state, silent) => {
    const start = state.pos;
    const pair = [["$$","$$"], ["\\[","\\]"], ["\\(","\\)"], ["$","$"]].find(p => state.src.startsWith(p[0], start));
    if (!pair || (pair[0] === "$" && /\s/.test(state.src[start+1] || " "))) return false;
    const first = start + pair[0].length, close = endOfMath(state.src, pair[1], first);
    if (close <= first || close >= state.posMax) return false;
    if (pair[0] === "$" && (/\s/.test(state.src[close-1]) || /\d/.test(state.src[close+1] || ""))) return false;
    if (!silent) {
        const token = state.push("tex", "", 0);
        token.content = state.src.slice(first, close);
        token.meta = {display:pair[0] === "$$" || pair[0] === "\\[", raw:state.src.slice(start, close + pair[1].length)};
    }
    state.pos = close + pair[1].length;
    return true;
});
md.block.ruler.before("paragraph", "displaytex", (state, start, end, silent) => {
    const line = n => state.src.slice(state.bMarks[n] + state.tShift[n], state.eMarks[n]);
    const opening = line(start);
    const pair = [["$$","$$"],["\\[","\\]"]].find(([open]) => opening.startsWith(open));
    if (!pair) return false;
    let text = opening.slice(pair[0].length), last = start, close = endOfMath(text, pair[1], 0);
    while (close < 0 && last + 1 < end) { text += "\n" + line(++last); close = endOfMath(text, pair[1], 0); }
    if (close < 0 || text.slice(close+pair[1].length).trim()) return false;
    if (silent) return true;
    const token = state.push("tex", "", 0);
    token.content = text.slice(0,close); token.meta = {display:true, raw:pair[0] + text};
    token.map = [start,last+1]; state.line = last+1; return true;
});
md.renderer.rules.tex = (tokens, i) => {
    const t = tokens[i];
    try { return katex.renderToString(t.content,{displayMode:t.meta.display,trust:false,throwOnError:true,
        strict:"error",maxExpand:700,maxSize:25,output:"htmlAndMathml"}); }
    catch (_) { return '<code class="math-error" title="Unsupported TeX. The source is preserved.">' + md.utils.escapeHtml(t.meta.raw) + '</code>'; }
};
window.showSource = source => { document.getElementById("preview").innerHTML = md.render(source); };
