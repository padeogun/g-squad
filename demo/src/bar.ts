// -------------------------------------------------------------------------------------
// The strip at the bottom of the demo copy: who you are being, the running order (each step
// switches to the right leader and opens the right page) and "Start again".
// Plain DOM, outside the app's own React tree, so the app itself is shown unchanged.
// -------------------------------------------------------------------------------------
import { CAST } from '../cast.mjs';
import { STORY } from '../story.mjs';
import './bar.css';

interface Actions {
  role: string;
  go: (role: string, path: string) => Promise<void>;
  restart: () => Promise<void>;
}
const STEP_KEY = 'gsquad-demo-step';

function el<K extends keyof HTMLElementTagNameMap>(tag: K, cls: string, text = ''): HTMLElementTagNameMap[K] {
  const e = document.createElement(tag);
  e.className = cls;
  e.textContent = text; // text only: nothing here is ever read as HTML
  return e;
}

export function mountBar({ role, go, restart }: Actions) {
  const steps = STORY.flatMap((part) => part.steps.map((s) => ({ ...s, part: part.title })));
  const at = steps.findIndex((s) => s.id === localStorage.getItem(STEP_KEY));
  const open = (i: number) => {
    localStorage.setItem(STEP_KEY, steps[i].id);
    void go(steps[i].role, steps[i].path);
  };

  const bar = el('div', 'demo-bar');
  bar.setAttribute('role', 'region');
  bar.setAttribute('aria-label', 'Demo controls');
  bar.append(el('strong', 'demo-tag', 'DEMO · made-up people. Never type real names'));

  const label = el('label', 'demo-who', 'Viewing as ');
  const pick = el('select', 'demo-select');
  for (const c of CAST) {
    const o = el('option', '', `${c.role} (${c.name})`);
    o.value = c.key;
    o.selected = c.key === role;
    pick.append(o);
  }
  pick.addEventListener('change', () => void go(pick.value, '/'));
  label.append(pick);
  bar.append(label);

  const now = el('span', 'demo-now', at >= 0 ? `${steps[at].id} ${steps[at].title}` : 'Press Next to begin');
  const back = el('button', 'demo-btn', 'Back');
  back.disabled = at <= 0;
  back.addEventListener('click', () => open(at - 1));
  const next = el('button', 'demo-btn demo-next', 'Next');
  next.disabled = at === steps.length - 1;
  next.addEventListener('click', () => open(at + 1));
  const list = el('button', 'demo-btn', 'Running order');
  bar.append(now, back, next, list);

  const panel = el('div', 'demo-panel');
  panel.hidden = true;
  for (const part of STORY) {
    panel.append(el('h2', 'demo-part', part.title));
    for (const s of part.steps) {
      const b = el('button', 'demo-step', `${s.id}  ${s.title}`);
      b.append(el('span', 'demo-role', CAST.find((c) => c.key === s.role)?.role ?? ''));
      if (steps[at]?.id === s.id) b.setAttribute('aria-current', 'step');
      b.addEventListener('click', () => open(steps.findIndex((x) => x.id === s.id)));
      panel.append(b);
    }
  }
  // Two presses, not a pop-up: a browser dialog would freeze a shared screen.
  const again = el('button', 'demo-btn demo-again', 'Start again with fresh data');
  let sure = false;
  again.addEventListener('click', () => {
    if (sure) void restart();
    sure = true;
    again.textContent = 'Press again to clear every change made in this demo';
  });
  panel.append(again);
  list.setAttribute('aria-expanded', 'false');
  list.addEventListener('click', () => {
    panel.hidden = !panel.hidden;
    list.setAttribute('aria-expanded', String(!panel.hidden));
  });
  document.body.append(panel, bar);
  document.body.classList.add('has-demo-bar');
}
