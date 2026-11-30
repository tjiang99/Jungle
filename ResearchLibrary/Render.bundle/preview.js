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
const DISPLAY_ENVS = ["equation*", "equation", "align*", "align", "aligned", "eqnarray*", "eqnarray", "gather*", "gather", "multline*", "multline"];
function normalizeDisplayEnv(env, body) {
    if (env === "equation" || env === "equation*" || env === "multline" || env === "multline*") {
        return body.trim();
    }
    if (env === "align" || env === "align*" || env === "eqnarray" || env === "eqnarray*") {
        return "\\begin{aligned}" + body + "\\end{aligned}";
    }
    if (env === "gather" || env === "gather*") {
        return "\\begin{gathered}" + body + "\\end{gathered}";
    }
    return "\\begin{" + env + "}" + body + "\\end{" + env + "}";
}
function matchEnvAt(src, start) {
    if (!src.startsWith("\\begin{", start)) return null;
    for (const env of DISPLAY_ENVS) {
        const openTag = "\\begin{" + env + "}";
        if (src.startsWith(openTag, start)) {
            const closeTag = "\\end{" + env + "}";
            const close = src.indexOf(closeTag, start + openTag.length);
            if (close >= 0) {
                return {
                    env,
                    body: src.slice(start + openTag.length, close),
                    endPos: close + closeTag.length,
                    raw: src.slice(start, close + closeTag.length)
                };
            }
        }
    }
    return null;
}
md.inline.ruler.before("escape", "tex", (state, silent) => {
    const start = state.pos;
    const envHit = matchEnvAt(state.src, start);
    if (envHit && envHit.endPos <= state.posMax) {
        if (!silent) {
            const token = state.push("tex", "", 0);
            token.content = normalizeDisplayEnv(envHit.env, envHit.body);
            token.meta = {display:true, raw:envHit.raw};
        }
        state.pos = envHit.endPos;
        return true;
    }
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
    if (pair) {
        let text = opening.slice(pair[0].length), last = start, close = endOfMath(text, pair[1], 0);
        while (close < 0 && last + 1 < end) { text += "\n" + line(++last); close = endOfMath(text, pair[1], 0); }
        if (close < 0 || text.slice(close+pair[1].length).trim()) return false;
        if (silent) return true;
        const token = state.push("tex", "", 0);
        token.content = text.slice(0,close); token.meta = {display:true, raw:pair[0] + text};
        token.map = [start,last+1]; state.line = last+1; return true;
    }
    const envName = DISPLAY_ENVS.find(e => opening.startsWith("\\begin{" + e + "}"));
    if (!envName) return false;
    const openTag = "\\begin{" + envName + "}", closeTag = "\\end{" + envName + "}";
    let text = opening.slice(openTag.length), last = start, close = text.indexOf(closeTag);
    while (close < 0 && last + 1 < end) { text += "\n" + line(++last); close = text.indexOf(closeTag); }
    if (close < 0 || text.slice(close + closeTag.length).trim()) return false;
    if (silent) return true;
    const token = state.push("tex", "", 0);
    token.content = normalizeDisplayEnv(envName, text.slice(0, close));
    token.meta = {display:true, raw:openTag + text};
    token.map = [start, last + 1]; state.line = last + 1; return true;
});
md.renderer.rules.tex = (tokens, i) => {
    const t = tokens[i];
    try {
        return katex.renderToString(t.content, {
            displayMode: t.meta.display,
            trust: false,
            throwOnError: true,
            strict: "ignore",
            maxExpand: 700,
            maxSize: 25,
            output: "htmlAndMathml",
            macros: {
                "\\ensuremath": "#1",
                "\\textsubscript": "_{\\text{#1}}",
                "\\textsuperscript": "^{\\text{#1}}"
            }
        });
    } catch (_) {
        return '<code class="math-error" title="Unsupported TeX. The source is preserved.">' + md.utils.escapeHtml(t.meta.raw) + '</code>';
    }
};
window.showSource = source => { document.getElementById("preview").innerHTML = md.render(source); };
