import {
  S,
  T,
  $,
  el,
  btn,
  icon,
  iconButton,
  select,
  row,
  modal,
  inputDialog,
  save,
  toast,
  pageLabel,
  menu,
  action,
} from './ui.mjs';
import { tagTitle } from './settings.mjs';
import { go, refreshMarks } from './reader.mjs';
import { artwork, editor } from './editor.mjs';
import { renderMath } from '../assets/math/render.mjs';
export const cardHooks = { chat: () => {}, tab: () => {} };
let undo = [],
  filter = '',
  term = '',
  section = 'pin',
  observer,
  quoteObserver;
export function resetCards() {
  undo = [];
  filter = '';
  term = '';
  observer?.disconnect();
  quoteObserver?.disconnect();
}
const name = (c) =>
  c.title || (c.kind === 'pin' ? T('图表便签', 'Pinned figure') : T('批注', 'Annotation'));
function pages(c) {
  return [...new Set(c.anchors.map((a) => a.page))].map(pageLabel).join(', ');
}
const cjkCharacters = String.raw`\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}\u3000-\u303f\uff00-\uffef`;
const tightWrap = new RegExp(String.raw`(?<=[-${cjkCharacters}])\n(?=\S)|(?<=\S)\n(?=[${cjkCharacters}])`, 'gu');
function reflowPassage(text) {
  return text.replace(/[ \t]*(?:\r\n?|\n)[ \t]*/g, '\n')
    .replace(/\u00ad\n(?=\S)/g, '')
    .replace(tightWrap, '')
    .replace(/(?<=\S)\n(?=\S)/g, ' ');
}
function changed() {
  save();
  refreshMarks();
  cardHooks.tab(section);
}
export function removeCard(c) {
  const i = S.state.cards.indexOf(c);
  if (i < 0) return;
  section = c.kind;
  undo.push({ i, c });
  S.state.cards.splice(i, 1);
  if (c.source) S.state.dismissed.push(c.source);
  changed();
  toast(T('已删除，可撤销', 'Removed. Undo is available.'));
}
function undelete() {
  const item = undo.pop();
  if (!item) return;
  S.state.cards.splice(item.i, 0, item.c);
  S.state.dismissed = S.state.dismissed.filter((s) => s !== item.c.source);
  changed();
}
function reorder(source, target, below) {
  if (!source || source === target || source.kind !== target.kind) return;
  const list = S.state.cards;
  list.splice(list.indexOf(source), 1);
  list.splice(list.indexOf(target) + (below ? 1 : 0), 0, source);
  changed();
}
function cardOptions(c, e) {
  const field = (symbol, label, input) =>
    el('label', { class: 'menuField' }, icon(symbol), el('span', { textContent: label }), input);
  const tools = [
    action('pencil', T('重命名', 'Rename'), async () => {
      const v = await inputDialog(T('卡片名称', 'Card title'), c.title || '');
      if (v !== null) {
        c.title = v;
        changed();
      }
    }),
    action('notebook-pen', T('编辑备注', 'Edit note'), async () => {
      const v = await inputDialog(T('个人备注', 'Personal note'), c.note || '', { multi: true });
      if (v !== null) {
        c.note = v;
        c.noteEditedAt = Date.now();
        changed();
      }
    }),
    action('message-square', T('问 AI', 'Ask AI'), () => cardHooks.chat(c)),
  ];
  if (c.kind === 'note' && c.text && S.copy) {
    tools.push(action('text-quote', c.plainTextLayout ? T('恢复默认排版', 'Use default formatting') : T('纯文本两端对齐', 'Justify plain text'), () => {
      c.plainTextLayout = !c.plainTextLayout;
      save();
      showCards('note', c.id);
    }));
  }
  if (c.kind === 'pin')
    tools.push(
      action('pen-line', T('标注图表', 'Mark up figure'), () => editor(c, () => showCards(section))),
      action('copy', T('复制图片', 'Copy image'), async () =>
        folio.copyImage((await artwork(c)).toDataURL())
      )
    );
  tools.push(
    el('hr'),
    field(
      'scaling',
      T('显示比例', 'Display size'),
      select(
        [0.8, 1, 1.25, 1.5, 2].map((x) => [String(x), x * 100 + '%']),
        String(c.scale || 1),
        (v) => {
          c.scale = Number(v);
          changed();
        }
      )
    )
  );
  if (c.kind === 'pin')
    tools.push(
      field(
        'palette',
        T('便签底色', 'Card background'),
        el('input', {
          type: 'color',
          value: c.color || '#ffffff',
          onchange: (e) => {
            c.color = e.target.value;
            changed();
          },
        })
      )
    );
  else
    tools.push(
      field(
        'highlighter',
        T('标签', 'Tag'),
        select(
          [['', T('独立笔记', 'Independent note')], ...S.settings.tags.map((t) => [t.id, tagTitle(t)])],
          c.tag || '',
          (v) => {
            c.tag = v;
            c.recolored = true;
            changed();
          }
        )
      )
    );
  tools.push(
    el('hr'),
    action('trash-2', T('删除', 'Delete'), () => removeCard(c), 'danger')
  );
  const bounds = e.currentTarget.getBoundingClientRect();
  menu(
    e.detail || e.type === 'contextmenu' ? e.clientX : bounds.left,
    e.detail || e.type === 'contextmenu' ? e.clientY : bounds.bottom,
    ...tools
  );
}
export function showCards(kind = section, focus) {
  section = kind;
  const host = $('rightContent');
  observer?.disconnect();
  quoteObserver?.disconnect();
  host.replaceChildren();
  if (!S.doc) return;
  const paper = S.id;
  const tools = el('div', { class: 'tools inspectorTools' });
  host.append(tools);
  if (kind === 'note') {
    const input = el('input', {
      type: 'search',
      value: term,
      placeholder: T('搜索批注或备注', 'Find annotations'),
    });
    input.oninput = () => {
      term = input.value;
      showCards(kind);
      const i = host.querySelector('input');
      i.focus();
    };
    tools.append(
      el('label', { class: 'filterField' }, icon('search'), input),
      el(
        'label',
        { class: 'filterField tagFilter' },
        icon('list-filter'),
        select(
          [['', T('所有标签', 'All tags')], ...S.settings.tags.map((t) => [t.id, tagTitle(t)])],
          filter,
          (v) => {
            filter = v;
            showCards(kind);
          }
        )
      )
    );
  }
  if (undo.length) tools.append(action('undo-2', T('撤销删除', 'Undo delete'), undelete));
  const list = S.state.cards.filter(
    (c) =>
      c.kind === kind &&
      (kind === 'pin' ||
        ((!filter || filter === c.tag) &&
          [c.text, c.title, c.note].some((s) => (s || '').toLowerCase().includes(term.toLowerCase()))))
  );
  if (!list.length)
    host.append(
      el(
        'div',
        { class: 'emptyPane' },
        icon(kind === 'pin' ? 'pin' : 'highlighter'),
        el('strong', {
          textContent:
            kind === 'pin'
              ? T('还没有便签', 'No pinned figures yet')
              : T('还没有批注', 'No annotations yet'),
        }),
        el('span', {
          textContent:
            kind === 'pin'
              ? T(
                  '用右上角的虚线框选中图表。\n点「固定」后，翻页时也能对照。',
                  'Select a figure with the dashed rectangle.\nPin it to keep it in view as you read.'
                )
              : T('选中原文并添加高亮或笔记。', 'Select a passage to highlight it or add a note.'),
        })
      )
    );
  observer = new IntersectionObserver(
    (entries) => {
      for (const e of entries) {
        if (!e.isIntersecting) continue;
        observer.unobserve(e.target);
        const card = S.state.cards.find((c) => c.id === e.target.dataset.id);
        if (!card) continue;
        artwork(card, 600)
          .then((canvas) => {
            if (e.target.isConnected && paper === S.id) e.target.src = canvas.toDataURL();
          })
          .catch(() => {});
      }
    },
    { root: host, rootMargin: '150px' }
  );
  quoteObserver = new ResizeObserver((entries) => {
    for (const { target } of entries) {
      const toggle = target.nextElementSibling;
      if (toggle && target.classList.contains('truncated'))
        toggle.hidden = target.scrollHeight <= target.clientHeight + 1;
    }
  });
  for (const c of list) {
    const box = el('article', { class: 'card', draggable: true });
    box.dataset.id = c.id;
    if (c.color) {
      box.style.background = c.color;
      box.style.color = '#222224';
    }
    const tag = S.settings.tags.find((t) => t.id === c.tag),
      jump = btn(
        pages(c),
        () => {
          const a = c.anchors[0];
          go(a.page, [a.rect[0], a.rect[3]], true);
        },
        'jump'
      );
    jump.append(icon('arrow-up-right'));
    const edit = async () => {
      const value = await inputDialog(T('编辑个人备注', 'Edit personal note'), c.note || '', {
        multi: true,
      });
      if (value !== null) {
        c.note = value;
        c.noteEditedAt = Date.now();
        changed();
      }
    };
    const head = row();
    box.append(head);
    const kindIcon = icon(c.kind === 'pin' ? 'pin' : 'highlighter');
    kindIcon.classList.add('cardKind');
    if (tag) kindIcon.style.color = tag.color;
    head.append(kindIcon, el('strong', { textContent: c.title || (tag ? tagTitle(tag) : name(c)) }));
    if (c.kind === 'note' && c.title && tag)
      head.append(el('span', { class: 'tag', textContent: tagTitle(tag) }));
    const more = iconButton('ellipsis', T('卡片操作', 'Card actions'), (e) => cardOptions(c, e));
    more.classList.add('cardAction');
    head.append(
      el('span', { class: 'space' }),
      more,
      iconButton(
        c.collapsed ? 'chevron-right' : 'chevron-down',
        T('折叠或展开', 'Collapse or expand'),
        () => {
          c.collapsed = !c.collapsed;
          changed();
        }
      )
    );
    if (!c.collapsed) {
      if (c.kind === 'pin') {
        const img = el('img', {
          alt: name(c),
          onclick: () => editor(c, () => showCards(kind)),
          oncontextmenu: (e) => {
            e.preventDefault();
            cardOptions(c, e);
          },
        });
        img.dataset.id = c.id;
        img.style.width = (c.scale || 1) * 100 + '%';
        img.style.maxWidth = (c.scale || 1) > 1 ? 'none' : '100%';
        const wrap = el('div', { class: 'art' }, img);
        const mark = action(
          'pen-line',
          T('标注图表', 'Mark up figure'),
          () => editor(c, () => showCards(kind)),
          'markFigure'
        );
        const preview = el('div', { class: 'figurePreview' }, wrap, mark);
        wrap.style.overflow = 'auto';
        box.append(preview);
        observer.observe(img);
      } else {
        const quote = el('div', { class: 'quote truncated' });
        quote.style.fontSize = 15.5 * (c.scale || 1) + 'px';
        if (c.plainTextLayout && S.copy) {
          quote.classList.add('plainPassage');
          quote.textContent = reflowPassage(c.text || '');
          box.onpointerdown = (e) => { box.draggable = !quote.contains(e.target); };
        } else {
          renderMath(c.text || '', quote, true);
        }
        const more = T('展开全文', 'Expand text');
        const toggle = btn(more, () => {
          const clipped = quote.classList.toggle('truncated');
          toggle.textContent = clipped ? more : T('收起全文', 'Show less');
          toggle.setAttribute('aria-expanded', String(!clipped));
        });
        toggle.hidden = true;
        toggle.setAttribute('aria-expanded', 'false');
        box.append(quote, toggle);
        quoteObserver.observe(quote);
      }
      if (c.note) {
        const memo = el('section', { class: 'memoBox', onclick: edit });
        if (c.noteEditedAt) {
          const edited = new Date(c.noteEditedAt);
          memo.append(el('time', { textContent: edited.toLocaleString(T('zh-CN', 'en-US'), {
            month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit',
          }) }));
        }
        memo.append(el('p', { class: 'memo', textContent: c.note }));
        box.append(memo);
      }
    }
    const editButton = iconButton('square-pen', T('编辑备注', 'Edit note'), edit);
    editButton.classList.add('cardAction');
    box.append(el('footer', {}, jump, el('span', { class: 'space' }), editButton));
    box.ondragstart = (e) => {
      if (!box.draggable) return;
      e.dataTransfer.setData('application/x-folio-card', c.id);
      e.dataTransfer.effectAllowed = 'copyMove';
      host.classList.add('dragging');
      dropZone.hidden = false;
      host.dataset.dropEdge = '';
    };
    box.ondragend = () => {
      dropZone.hidden = true;
      host.classList.remove('dragging');
      delete host.dataset.dropEdge;
    };
    box.ondragover = (e) => {
      if (e.dataTransfer.types.includes('application/x-folio-card')) e.preventDefault();
    };
    box.ondrop = (e) => {
      const from = S.state.cards.find(
        (s) => s.id === e.dataTransfer.getData('application/x-folio-card')
      );
      if (!from) return;
      e.preventDefault();
      e.stopPropagation();
      const b = host.getBoundingClientRect();
      if (e.clientX > b.right - 32) removeCard(from);
      else reorder(from, c, e.clientY > box.getBoundingClientRect().top + box.offsetHeight / 2);
    };
    host.append(box);
  }
  const dropZone = el('div', {
    class: 'dragDelete',
    textContent: T('松开删除', 'Drop to delete'),
    hidden: true,
  });
  dropZone.ondragover = (e) => e.preventDefault();
  dropZone.ondrop = (e) => {
    e.preventDefault();
    const c = S.state.cards.find((c) => c.id === e.dataTransfer.getData('application/x-folio-card'));
    if (c) removeCard(c);
  };
  host.append(dropZone);
  host.ondragover = (e) => {
    const b = host.getBoundingClientRect();
    if (host.classList.contains('dragging'))
      host.dataset.dropEdge = e.clientX > b.right - 32 ? 'active' : '';
    if (e.clientY < b.top + 35) host.scrollTop -= 12;
    if (e.clientY > b.bottom - 35) host.scrollTop += 12;
  };
  if (focus)
    host.querySelector('[data-id="' + CSS.escape(focus) + '"]')?.scrollIntoView({ block: 'center' });
}
export async function exportNotes() {
  const id = S.id,
    state = structuredClone(S.state),
    sections = ['# ' + S.name, ''],
    pictures = [];
  const tags = [...S.settings.tags, { id: '', name: T('独立笔记', 'Independent notes') }];
  for (const tag of tags) {
    const group = state.cards.filter(
      (c) => c.kind === 'note' && (S.settings.tags.some((t) => t.id === c.tag) ? c.tag : '') === tag.id
    );
    if (!group.length) continue;
    sections.push('## ' + tagTitle(tag), '');
    for (const c of group)
      sections.push(
        '### ' + (c.title ? c.title + ' · ' : '') + pages(c),
        '',
        ...c.text.split('\n').map((s) => '> ' + s),
        '',
        c.note || '',
        ''
      );
  }
  const pins = state.cards.filter((c) => c.kind === 'pin');
  if (pins.length) sections.push('## ' + T('固定图表', 'Pinned figures'), '');
  for (const c of pins) {
    if (S.id !== id) throw Error(T('文档已切换', 'Document changed'));
    const canvas = await artwork(c, 3000);
    sections.push(
      '### ' + (c.title ? c.title + ' · ' : '') + pages(c),
      '',
      { figure: pictures.length },
      '',
      c.note || '',
      ''
    );
    pictures.push(canvas.toDataURL());
  }
  await folio.exportNotes(id, sections, pictures);
}
