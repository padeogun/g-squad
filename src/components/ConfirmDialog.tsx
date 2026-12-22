// -------------------------------------------------------------------------------------
// Accessible confirmation and short-input dialogs built on native <dialog>.
// Replaces blocking browser window.confirm() and window.prompt() calls with a keyboard-
// accessible, TEC-styled dialog that works across light mode, dark mode and all looks.
// -------------------------------------------------------------------------------------
import { createContext, useCallback, useContext, useEffect, useId, useRef, useState, type FormEvent, type ReactNode } from 'react';
import { TEC } from '../design-system';

const { Button } = TEC;

export interface ConfirmOptions {
  title: string;
  message: string;
  confirmLabel?: string;
  cancelLabel?: string;
  tone?: 'primary' | 'danger';
}

export interface PromptOptions {
  title: string;
  message?: string;
  label: string;
  placeholder?: string;
  maxLength?: number;
  defaultValue?: string;
  confirmLabel?: string;
  cancelLabel?: string;
}

interface DialogApi {
  confirm: (opts: ConfirmOptions) => Promise<boolean>;
  prompt: (opts: PromptOptions) => Promise<string | null>;
}

// Fallback when a component is rendered in isolation (e.g. unit tests) without DialogProvider.
const fallbackApi: DialogApi = {
  confirm: async (opts) => window.confirm(opts.message),
  prompt: async (opts) => window.prompt(opts.message ?? opts.title, opts.defaultValue ?? ''),
};

const DialogContext = createContext<DialogApi>(fallbackApi);

// oxlint-disable-next-line react/only-export-components -- the hook belongs with its provider
export function useConfirm() {
  return useContext(DialogContext).confirm;
}

// oxlint-disable-next-line react/only-export-components -- the hook belongs with its provider
export function usePrompt() {
  return useContext(DialogContext).prompt;
}

type ActiveRequest =
  | { kind: 'confirm'; opts: ConfirmOptions; resolve: (value: boolean) => void }
  | { kind: 'prompt'; opts: PromptOptions; resolve: (value: string | null) => void };

export function DialogProvider({ children }: { children: ReactNode }) {
  const [active, setActive] = useState<ActiveRequest | null>(null);
  const [inputValue, setInputValue] = useState('');
  const dialogRef = useRef<HTMLDialogElement>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  const cancelBtnRef = useRef<HTMLButtonElement>(null);
  const returnFocusRef = useRef<HTMLElement | null>(null);
  const titleId = useId();
  const descId = useId();
  const inputId = useId();

  const confirm = useCallback(
    (opts: ConfirmOptions) =>
      new Promise<boolean>((resolve) => {
        returnFocusRef.current = document.activeElement as HTMLElement | null;
        setActive({ kind: 'confirm', opts, resolve });
      }),
    [],
  );

  const prompt = useCallback(
    (opts: PromptOptions) =>
      new Promise<string | null>((resolve) => {
        returnFocusRef.current = document.activeElement as HTMLElement | null;
        setInputValue(opts.defaultValue ?? '');
        setActive({ kind: 'prompt', opts, resolve });
      }),
    [],
  );

  const closeWith = useCallback((result: boolean | string | null) => {
    setActive((cur) => {
      if (!cur) return null;
      if (cur.kind === 'confirm') cur.resolve(Boolean(result));
      else cur.resolve(typeof result === 'string' ? result : null);
      return null;
    });
    const el = dialogRef.current;
    if (el) {
      if (typeof el.close === 'function' && el.open) el.close();
      else el.removeAttribute('open');
    }
    returnFocusRef.current?.focus();
    returnFocusRef.current = null;
  }, []);

  useEffect(() => {
    const el = dialogRef.current;
    if (!active || !el) return;
    if (typeof el.showModal === 'function') {
      if (!el.open) el.showModal();
    } else {
      // JSDOM fallback when HTMLDialogElement.showModal is unavailable.
      el.setAttribute('open', '');
    }
    if (active.kind === 'prompt') inputRef.current?.focus();
    else cancelBtnRef.current?.focus();
  }, [active]);

  function onFormSubmit(e: FormEvent) {
    e.preventDefault();
    if (!active) return;
    if (active.kind === 'confirm') closeWith(true);
    else closeWith(inputValue);
  }

  return (
    <DialogContext.Provider value={{ confirm, prompt }}>
      {children}
      <dialog
        ref={dialogRef}
        className="app-dialog"
        aria-labelledby={titleId}
        aria-describedby={active && (active.kind === 'confirm' || active.opts.message) ? descId : undefined}
        onCancel={(e) => {
          e.preventDefault();
          closeWith(active?.kind === 'prompt' ? null : false);
        }}
        onClick={(e) => {
          // Backdrop click closes the dialog without confirming.
          if (e.target === dialogRef.current) closeWith(active?.kind === 'prompt' ? null : false);
        }}
      >
        {active && (
          <form className="app-dialog-box" onSubmit={onFormSubmit} noValidate>
            <div className="app-dialog-head">
              <h2 id={titleId} className="app-dialog-title">
                {active.opts.title}
              </h2>
            </div>
            <div className="app-dialog-body">
              {active.opts.message && (
                <p id={descId} className="app-dialog-message">
                  {active.opts.message}
                </p>
              )}
              {active.kind === 'prompt' && (
                <label className="tec-field" htmlFor={inputId}>
                  <span>{active.opts.label}</span>
                  <input
                    ref={inputRef}
                    id={inputId}
                    className="tec-input"
                    type="text"
                    placeholder={active.opts.placeholder}
                    maxLength={active.opts.maxLength}
                    value={inputValue}
                    onChange={(e) => setInputValue(e.target.value)}
                  />
                </label>
              )}
            </div>
            <div className="app-dialog-foot">
              <button
                ref={cancelBtnRef}
                type="button"
                className="tec-btn tec-btn-quiet"
                onClick={() => closeWith(active.kind === 'prompt' ? null : false)}
              >
                {active.opts.cancelLabel ?? 'Cancel'}
              </button>
              <Button
                type="submit"
                variant="primary"
                className={active.kind === 'confirm' && active.opts.tone === 'danger' ? 'app-btn-danger' : undefined}
              >
                {active.opts.confirmLabel ?? (active.kind === 'prompt' ? 'Submit' : 'Confirm')}
              </Button>
            </div>
          </form>
        )}
      </dialog>
    </DialogContext.Provider>
  );
}
