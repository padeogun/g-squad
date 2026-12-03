// -------------------------------------------------------------------------------------
// FeedbackButton: a floating button available to every signed-in leader. Opens a modal
// where they can categorise and describe their feedback. The current page path is
// captured automatically so reviewers know which screen the feedback relates to.
//
// Saves to app_feedback (migration 46). The Operations Lead and G-Squad Coordinator
// review all feedback at /admin/feedback. Migration 49: up to 10 a day per leader, kept
// 12 months; record ids are taken out of the page address before it is saved.
// -------------------------------------------------------------------------------------
import { useState, type ChangeEvent, type FormEvent } from 'react';
import { useLocation } from 'react-router-dom';
import { TEC } from '../design-system';
import { friendlyError } from '../data/errors';
import { safePagePath, useSubmitFeedback, type FeedbackCategory } from '../data/feedback';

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

  const [open, setOpen]       = useState(false);
  const [category, setCategory] = useState<FeedbackCategory>('suggestion');
  const [body, setBody]       = useState('');

  function handleOpen() {
    submit.reset();
    setCategory('suggestion');
    setBody('');
    setOpen(true);
  }

  function handleClose() {
    setOpen(false);
  }

  function handleSubmit(e: FormEvent) {
    e.preventDefault();
    if (body.trim().length < 10) return;
    submit.mutate(
      { category, body: body.trim(), pagePath: safePagePath(location.pathname) },
      { onSuccess: () => { setBody(''); setCategory('suggestion'); } }
    );
  }

  return (
    <>
      {/* Floating trigger button */}
      <button
        type="button"
        className="app-feedback-trigger"
        aria-label="Send feedback"
        onClick={handleOpen}
      >
        Feedback
      </button>

      {/* Modal overlay */}
      {open && (
        <div
          className="app-feedback-overlay"
          role="dialog"
          aria-modal="true"
          aria-label="Send feedback"
        >
          <div className="app-feedback-modal">
            <div className="app-feedback-header">
              <span style={{ fontWeight: 'var(--font-semibold)' }}>Send feedback</span>
              <button
                type="button"
                className="app-feedback-close"
                aria-label="Close feedback"
                onClick={handleClose}
              >
                ✕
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
                  <textarea
                    id="feedback-body"
                    className="tec-input"
                    rows={4}
                    maxLength={2000}
                    value={body}
                    onChange={(e: ChangeEvent<HTMLTextAreaElement>) => setBody(e.target.value)}
                    style={{ resize: 'vertical' }}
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
