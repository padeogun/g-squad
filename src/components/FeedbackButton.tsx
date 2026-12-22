// -------------------------------------------------------------------------------------
// FeedbackButton: a floating button available to every signed-in leader. Opens a modal
// where they can categorise and describe their feedback. The current page path is
// captured automatically so reviewers know which screen the feedback relates to.
//
// Saves to app_feedback (migration 46). The Operations Lead and G-Squad Coordinator
// review all feedback at /admin/feedback. Migration 49: up to 10 a day per leader, kept
// 12 months; record ids are taken out of the page address before it is saved.
// -------------------------------------------------------------------------------------
import { useEffect, useId, useRef, useState, type ChangeEvent, type FormEvent } from 'react';
import { useLocation } from 'react-router-dom';
import { TEC } from '../design-system';
import { friendlyError } from '../data/errors';
import { safePagePath, useSubmitFeedback, type FeedbackCategory } from '../data/feedback';
import { AutoText } from './AutoText';

const { Button, Notice, SelectField } = TEC;

const CATEGORIES: { value: FeedbackCategory; label: string }[] = [
  { value: 'bug',        label: 'Something is broken' },
  { value: 'suggestion', label: 'Suggestion' },
  { value: 'question',   label: 'Question' },
  { value: 'other',      label: 'Other' },
];

export function FeedbackButton() {
  const location = useLocation();
  const submit = useSubmitFeedback();
  const titleId = useId();
  const triggerRef = useRef<HTMLButtonElement>(null);
  const closeRef = useRef<HTMLButtonElement>(null);

  const [open, setOpen]       = useState(false);
  const [category, setCategory] = useState<FeedbackCategory>('suggestion');
  const [body, setBody]       = useState('');

  // Close on Escape and move focus cleanly into the modal / back to the trigger.
  useEffect(() => {
    if (!open) return;
    const target = document.getElementById('feedback-category') ?? closeRef.current;
    target?.focus();
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        setOpen(false);
        triggerRef.current?.focus();
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [open]);

  function handleOpen() {
    submit.reset();
    setCategory('suggestion');
    setBody('');
    setOpen(true);
  }

  function handleClose() {
    setOpen(false);
    triggerRef.current?.focus();
  }

  function handleSubmit(e: FormEvent) {
    e.preventDefault();
    if (body.trim().length < 10) return;
    submit.mutate(
      { category, body: body.trim(), pagePath: safePagePath(location.pathname) },
      { onSuccess: () => { setBody(''); setCategory('suggestion'); } },
    );
  }

  return (
    <>
      {/* Floating trigger button */}
      <button
        ref={triggerRef}
        type="button"
        className="app-feedback-trigger"
        aria-label="Send feedback"
        aria-haspopup="dialog"
        aria-expanded={open}
        onClick={handleOpen}
      >
        <svg
          width={15}
          height={15}
          viewBox="0 0 24 24"
          fill="none"
          stroke="currentColor"
          strokeWidth={2.2}
          strokeLinecap="round"
          strokeLinejoin="round"
          aria-hidden="true"
        >
          <path d="M21 12a8.5 8.5 0 0 1-8.5 8.5H5l-2 2V12a8.5 8.5 0 1 1 18 0z" />
        </svg>
        <span>Feedback</span>
      </button>

      {/* Modal overlay */}
      {open && (
        <div
          className="app-feedback-overlay"
          role="dialog"
          aria-modal="true"
          aria-labelledby={titleId}
          onClick={(e) => {
            if (e.target === e.currentTarget) handleClose();
          }}
        >
          <div className="app-feedback-modal">
            <div className="app-feedback-header">
              <h2 id={titleId} className="app-feedback-title">Send feedback</h2>
              <button
                ref={closeRef}
                type="button"
                className="app-feedback-close"
                aria-label="Close feedback"
                onClick={handleClose}
              >
                <svg width={18} height={18} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2} strokeLinecap="round" aria-hidden="true">
                  <path d="M6 6l12 12M18 6L6 18" />
                </svg>
              </button>
            </div>

            {submit.isSuccess ? (
              <div className="app-feedback-body">
                <Notice tone="ok" title="Thanks!">
                  Your feedback has been sent.
                </Notice>
                <Button variant="secondary" onClick={handleClose}>Close</Button>
              </div>
            ) : (
              <form className="app-feedback-body app-form" onSubmit={handleSubmit} noValidate>
                <p className="type-caption" style={{ margin: 0 }}>
                  About: <strong>{safePagePath(location.pathname)}</strong>
                </p>
                <p className="type-caption" style={{ margin: 0 }}>
                  Please describe the app, not people: no names, contact details or pastoral matters.
                  Feedback is kept for 12 months. Up to 10 a day.
                </p>

                <SelectField
                  id="feedback-category"
                  label="Type"
                  value={category}
                  onChange={(e: ChangeEvent<HTMLSelectElement>) =>
                    setCategory(e.target.value as FeedbackCategory)
                  }
                  options={CATEGORIES}
                />

                <label className="tec-field" htmlFor="feedback-body">
                  <span>Details <span className="tec-hint">(min 10 characters)</span></span>
                  <AutoText
                    id="feedback-body"
                    minRows={4}
                    maxLength={2000}
                    value={body}
                    onChange={(e: ChangeEvent<HTMLTextAreaElement>) => setBody(e.target.value)}
                  />
                  <span className="tec-hint" style={{ textAlign: 'right' }}>
                    {body.length} / 2000
                  </span>
                </label>

                {submit.isError && (
                  <Notice tone="danger" title="Couldn't send">
                    {friendlyError(submit.error)}
                  </Notice>
                )}

                <div className="tec-row" style={{ padding: 0 }}>
                  <Button
                    type="submit"
                    variant="primary"
                    disabled={body.trim().length < 10 || submit.isPending}
                  >
                    {submit.isPending ? 'Sending…' : 'Send feedback'}
                  </Button>
                  <Button type="button" variant="quiet" onClick={handleClose}>
                    Cancel
                  </Button>
                </div>
              </form>
            )}
          </div>
        </div>
      )}
    </>
  );
}
