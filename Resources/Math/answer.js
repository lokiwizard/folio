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

// Build prose and code as text nodes. Only KaTeX creates math markup.
function appendMarkdown(source, nodes, formulas, allowBlocks, passage = false) {
    const tokens = passage ? /`+|\\\$|\$\$|\\\(|\\\[|\$(?!\s)/g :
        allowBlocks ? new RegExp(answerTokens) : new RegExp(inlineTokens, "g");
    let target = nodes;
    let emphasis = "";
    let start = 0, match;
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
            const closing = new RegExp("^ {0,3}" + fence[0] + "{" + fence.length + ",}[ \\t]*(?=\\r?$)", "gm");
            closing.lastIndex = tokens.lastIndex;
            tokens.lastIndex = closing.exec(source) ? closing.lastIndex : source.length;
            const code = document.createElement("code");
            code.textContent = source.slice(match.index, tokens.lastIndex);
            target.append(source.slice(start, match.index), code);
            start = tokens.lastIndex;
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
            code.textContent = source.slice(match.index, tokens.lastIndex);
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
    appendMarkdown(source, nodes, formulas, true, passage);
    previousFormulas = formulas;
    const offsets = Array.from(node.querySelectorAll(".answer-table"), t => t.scrollLeft);
    node.replaceChildren(nodes);
    if (offsets.some(x => x !== 0)) {
        node.querySelectorAll(".answer-table").forEach((t, i) => { if (offsets[i]) t.scrollLeft = offsets[i]; });
    }
}

function renderAnswer(source, dark, passageSize = 0) {
    document.documentElement.style.colorScheme = dark ? "dark" : "light";
    answer.classList.toggle("passage", passageSize > 0);
    answer.style.fontSize = passageSize > 0 ? passageSize + "px" : "";
    renderContent(source, answer, passageSize > 0);
}

new ResizeObserver(() => {
    window.webkit.messageHandlers.answerHeight.postMessage(Math.ceil(answer.getBoundingClientRect().height));
}).observe(answer);
