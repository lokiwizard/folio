"use strict";
const answer = document.getElementById("answer");
let previousFormulas = new Map();

const inlineTokens = /\\[\*_]|\*\*|__|`+|\\\$|\$\$|\\\(|\\\[|\$(?!\s)/;
const blockTokens = /^ {0,3}\\?(#{1,6})[ \t]+([^\r\n]*)(?:\r\n?|\n|$)|^ {0,3}(`{3,}|~{3,})[^\r\n]*(?:\r\n?|\n|$)/;
// Recognize a table only when the next line can be a column separator.
const tableHeader = /^(?! {4}|\t)(?=[^\r\n]*\|)([^\r\n]+)(?=\r?\n {0,3}[:|\-][ \t:|\-]*\r?$)/;
const answerTokens = new RegExp([blockTokens, tableHeader, inlineTokens].map(r => r.source).join("|"), "gm");

function tableCells(row) {
    const line = row.trim();
    // Pipes inside a code span or a delimited formula belong to the cell.
    const tokens = /(`+)(?!`).*?\1(?!`)|\\\(.*?\\\)|\\\[.*?\\\]|\$\$.*?\$\$|\$(?!\s)(?:\\.|[^$\\])+?(?<!\s)\$(?!\d)|\\.|\|/g;
    const cells = [];
    let cell = "", start = 0, divider = -1;
    for (const match of line.matchAll(tokens)) {
        const token = match[0];
        cell += line.slice(start, match.index);
        if (token === "|") {
            if (match.index !== 0) cells.push(cell.trim());
            cell = "";
            divider = match.index;
        } else {
            cell += token === "\\|" ? "|" : match[1] ? token.replaceAll("\\|", "|") : token;
        }
        start = match.index + token.length;
    }
    if (divider < 0) return null;
    if (divider !== line.length - 1) cells.push((cell + line.slice(start)).trim());
    return cells;
}

function readTable(source, header, separatorStart, formulas) {
    function lineEnd(start) {
        const newline = source.indexOf("\n", start);
        return newline < 0 ? source.length : newline;
    }
    const labels = tableCells(header);
    const separatorEnd = lineEnd(separatorStart);
    const divider = source.slice(separatorStart, separatorEnd).trim();
    const columns = tableCells(divider) || [divider];
    if (!labels?.length || columns.length !== labels.length || !columns.every(c => /^:?-+:?$/.test(c))) return null;

    const align = columns.map(c => c.endsWith(":") ? (c.startsWith(":") ? "center" : "right") : "left");
    const viewport = document.createElement("div");
    viewport.className = "answer-table";
    viewport.tabIndex = 0;
    const table = document.createElement("table");
    viewport.append(table);
    function appendRow(section, cells, heading) {
        const row = section.insertRow();
        for (let i = 0; i < labels.length; i++) {
            const cell = document.createElement(heading ? "th" : "td");
            if (heading) cell.scope = "col";
            cell.style.textAlign = align[i];
            appendMarkdown(cells[i] || "", cell, formulas, false);
            row.append(cell);
        }
    }
    appendRow(table.createTHead(), labels, true);
    const body = table.createTBody();
    let next = Math.min(source.length, separatorEnd + 1);
    while (next < source.length) {
        const end = lineEnd(next);
        const line = source.slice(next, end);
        if (blockTokens.test(line) || /^(?: {4}|\t)/.test(line)) break;
        const cells = tableCells(line);
        if (!cells) break;
        appendRow(body, cells, false);
        next = Math.min(source.length, end + 1);
    }
    return {viewport, next};
}

const languageLabels = new Map(Object.entries({
    py: "Python", python: "Python", python3: "Python", js: "JavaScript", javascript: "JavaScript",
    ts: "TypeScript", typescript: "TypeScript", swift: "Swift", cpp: "C++", "c++": "C++", c: "C",
    cs: "C#", "c#": "C#", java: "Java", go: "Go", rs: "Rust", rust: "Rust", json: "JSON",
    bash: "Bash", sh: "Shell", shell: "Shell", zsh: "Zsh", sql: "SQL", yaml: "YAML", md: "Markdown"
}));
const keywords = new Set(("and as async await break case catch class const continue def defer do elif else enum " +
    "except export extends false False finally fn for from func function guard if import in is let match " +
    "mut new nil None not null of or pass private public raise return self static struct switch throw " +
    "true True try type var void while with yield").split(" "));

// Keep source text intact for selection and copying, even for HTML and incomplete streams.
function paintCode(code, text, language) {
    if (!language || language === "Markdown" || text.length > 64000) {
        code.textContent = text;
        return;
    }
    const comment = /^(Python|Bash|Shell|Zsh|YAML)$/.test(language) ? /#[^\n\r]*/ :
        language === "SQL" ? /--[^\n\r]*/ : /\/\/[^\n\r]*|\/\*[\s\S]*?\*\//;
    const token = /("(?:\\.|[^"\\\r\n])*"|'(?:\\.|[^'\\\r\n])*'|`(?:\\.|[^`\\\r\n])*`)|(\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b)|\b[A-Za-z_]\w*\b/;
    const tokens = new RegExp("(" + comment.source + ")|" + token.source, "g");
    let start = 0;
    for (const match of text.matchAll(tokens)) {
        const [value, note, literal, number] = match;
        const style = note ? "comment" : literal ? "string" : number ? "number" : keywords.has(value) ? "keyword" : "";
        if (!style) continue;
        const span = document.createElement("span");
        span.className = style;
        span.textContent = value;
        code.append(text.slice(start, match.index), span);
        start = match.index + value.length;
    }
    code.append(text.slice(start));
}

function codeBlock(text, info, previous) {
    const chinese = document.documentElement.lang === "zh-Hans";
    const language = languageLabels.get(info.toLowerCase());
    const name = language || info || (chinese ? "代码" : "Code");
    // A new chunk below a finished example should not tokenize that example again.
    if (previous && previous.lang === document.documentElement.lang &&
        previous.querySelector(".code-header span").textContent === name &&
        previous.querySelector("code").textContent === text) return previous;
    const block = document.createElement("section");
    block.className = "code-block";
    block.lang = document.documentElement.lang;
    const header = document.createElement("div");
    header.className = "code-header";
    const label = document.createElement("span");
    label.textContent = name;
    const wrap = document.createElement("button");
    wrap.className = "wrap-code";
    wrap.textContent = chinese ? "换行" : "Wrap";
    wrap.title = chinese ? "自动换行" : "Wrap lines";
    function setWrap(enabled) {
        block.classList.toggle("wrapped", enabled);
        wrap.setAttribute("aria-pressed", String(enabled));
    }
    setWrap(previous?.classList.contains("wrapped") ?? false);
    wrap.onclick = () => setWrap(!block.classList.contains("wrapped"));
    const copy = document.createElement("button");
    copy.className = "copy-code";
    const title = chinese ? "复制" : "Copy";
    copy.textContent = title;
    copy.setAttribute("aria-label", chinese ? "复制代码" : "Copy code");
    copy.disabled = !text;
    let timer;
    copy.onclick = async event => {
        if (!event.isTrusted) return;
        let ok = false;
        try { ok = await window.webkit.messageHandlers.copyCode.postMessage(text); } catch {}
        copy.textContent = ok ? (chinese ? "已复制" : "Copied") : (chinese ? "复制失败" : "Copy failed");
        clearTimeout(timer);
        timer = setTimeout(() => { copy.textContent = title; }, 1500);
    };
    header.append(label, wrap, copy);
    const pre = document.createElement("pre");
    pre.tabIndex = 0;
    const code = document.createElement("code");
    paintCode(code, text, language);
    pre.append(code);
    block.append(header, pre);
    return block;
}

// Build prose and code as text nodes. Only KaTeX creates math markup.
function appendMarkdown(source, nodes, formulas, allowBlocks, passage = false, blocks = []) {
    const tokens = passage ? /`+|\\\$|\$\$|\\\(|\\\[|\$(?!\s)/g :
        allowBlocks ? new RegExp(answerTokens) : new RegExp(inlineTokens, "g");
    let target = nodes;
    let emphasis = "";
    let start = 0, blockIndex = 0, match;
    while ((match = tokens.exec(source))) {
        const [, hashes, title, fence, header] = match;
        if (header !== undefined) {
            const separatorStart = tokens.lastIndex + (source[tokens.lastIndex] === "\r" ? 2 : 1);
            const table = readTable(source, header, separatorStart, formulas);
            if (table) {
                target.append(source.slice(start, match.index));
                if (emphasis) nodes.append(emphasis, ...target.childNodes);
                target = nodes;
                emphasis = "";
                nodes.append(table.viewport);
                start = tokens.lastIndex = table.next;
                continue;
            }
            // A mismatched separator is prose. Resume at its first inline token.
            const first = inlineTokens.exec(header);
            if (!first) continue;
            first.index += match.index;
            match = first;
            tokens.lastIndex = first.index + first[0].length;
        }
        if (hashes) {
            target.append(source.slice(start, match.index));
            if (emphasis) nodes.append(emphasis, ...target.childNodes);
            target = nodes;
            emphasis = "";
            const heading = document.createElement("h" + hashes.length);
            appendMarkdown(title.replace(/[ \t]+#+[ \t]*$/, "").trimEnd(), heading, formulas, false);
            nodes.append(heading);
            start = tokens.lastIndex;
            continue;
        }
        if (fence) {
            const info = match[0].trimStart().slice(fence.length).trim().split(/\s+/, 1)[0];
            const closing = new RegExp("^ {0,3}" + fence[0] + "{" + fence.length + ",}[ \\t]*(?:\\r\\n?|\\n|$)", "gm");
            closing.lastIndex = tokens.lastIndex;
            const end = closing.exec(source);
            const text = source.slice(tokens.lastIndex, end ? end.index : source.length);
            target.append(source.slice(start, match.index).replace(/(?:\r?\n){1,2}$/, ""));
            if (emphasis) nodes.append(emphasis, ...target.childNodes);
            target = nodes;
            emphasis = "";
            nodes.append(codeBlock(end ? text.replace(/\r?\n$/, "") : text, info, blocks[blockIndex++]));
            start = tokens.lastIndex = end ? closing.lastIndex : source.length;
            continue;
        }
        const open = match[0];
        if (open === "\\$") continue;
        if (open === "**" || open === "__") {
            if (emphasis && open !== emphasis) continue;
            target.append(source.slice(start, match.index));
            start = tokens.lastIndex;
            if (!emphasis) {
                emphasis = open;
                target = document.createElement("strong");
            } else {
                nodes.append(target);
                target = nodes;
                emphasis = "";
            }
            continue;
        }
        if (open.length === 2 && open[0] === "\\" && (open[1] === "*" || open[1] === "_")) {
            target.append(source.slice(start, match.index), open[1]);
            start = tokens.lastIndex;
            continue;
        }
        if (open.startsWith("`")) {
            target.append(source.slice(start, match.index));
            const code = document.createElement("code");
            const closeAt = source.indexOf(open, tokens.lastIndex);
            tokens.lastIndex = closeAt < 0 ? source.length : closeAt + open.length;
            code.textContent = passage || closeAt < 0 ? source.slice(match.index, tokens.lastIndex)
                : source.slice(match.index + open.length, closeAt);
            target.append(code);
            start = tokens.lastIndex;
            continue;
        }
        const display = open === "$$" || open === "\\[";
        const close = open === "\\[" ? "\\]" : open === "\\(" ? "\\)" : open;
        const from = tokens.lastIndex;
        let end = from;
        while ((end = source.indexOf(close, end)) !== -1) {
            let back = end;
            while (back > from && source[back - 1] === "\\") back--;
            if ((end - back) % 2 === 0) break;
            end += close.length;
        }
        if (end < 0) {
            if (open !== "$") break;
            continue;
        }
        const math = source.slice(from, end);
        if (!math.trim() || (open === "$" && (/\s$|\n/.test(math) || /\d/.test(source[end + 1] || "")))) continue;
        const literal = source.slice(match.index, end + close.length);
        let element = formulas.get(literal) || previousFormulas.get(literal);
        if (!element) {
            element = document.createElement(display ? "div" : "span");
            element.className = display ? "formula display" : "formula";
            try {
                katex.render(math, element, {displayMode: display, output: "mathml", trust: false,
                                             maxExpand: 500, maxSize: 20, throwOnError: true, strict: "ignore"});
            } catch {
                element.textContent = literal;
            }
        }
        formulas.set(literal, element);
        target.append(source.slice(start, match.index), element.cloneNode(true));
        start = tokens.lastIndex = end + close.length;
    }
    target.append(source.slice(start));
    if (emphasis) nodes.append(emphasis, ...target.childNodes);
}

function renderContent(source, node, passage = false) {
    if (passage && !/\$|\\[([]/.test(source)) {
        node.textContent = source;
        return;
    }
    const nodes = document.createDocumentFragment();
    const formulas = new Map();
    const scrollable = ".answer-table, .code-block pre";
    const offsets = Array.from(node.querySelectorAll(scrollable), t => t.scrollLeft);
    appendMarkdown(source, nodes, formulas, true, passage, node.querySelectorAll(".code-block"));
    previousFormulas = formulas;
    node.replaceChildren(nodes);
    if (offsets.some(x => x !== 0)) {
        node.querySelectorAll(scrollable).forEach((t, i) => { if (offsets[i]) t.scrollLeft = offsets[i]; });
    }
}

function renderAnswer(source, dark, passage, size, language) {
    document.documentElement.style.colorScheme = dark ? "dark" : "light";
    document.documentElement.classList.toggle("dark", dark);
    document.documentElement.lang = language;
    answer.classList.toggle("passage", passage);
    answer.style.fontSize = size + "px";
    renderContent(source, answer, passage);
}

new ResizeObserver(() => {
    window.webkit.messageHandlers.answerHeight.postMessage(Math.ceil(answer.getBoundingClientRect().height));
}).observe(answer);
