// Tests for the accessible ConfirmDialog and PromptDialog provider.
import { useState } from 'react';
import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { describe, expect, it } from 'vitest';
import { DialogProvider, useConfirm, usePrompt } from './ConfirmDialog';

function Harness() {
  const confirm = useConfirm();
  const prompt = usePrompt();
  const [result, setResult] = useState('none');

  return (
    <div>
      <button
        type="button"
        onClick={async () => {
          const ok = await confirm({
            title: 'Remove item?',
            message: 'This cannot be undone.',
            confirmLabel: 'Remove',
            tone: 'danger',
          });
          setResult(ok ? 'confirmed' : 'cancelled');
        }}
      >
        Ask confirm
      </button>
      <button
        type="button"
        onClick={async () => {
          const val = await prompt({
            title: 'Ask to delete',
            message: 'Optional short reason.',
            label: 'Reason',
            confirmLabel: 'Send request',
          });
          setResult(val === null ? 'dismissed' : `reason:${val}`);
        }}
      >
        Ask prompt
      </button>
      <span data-testid="result">{result}</span>
    </div>
  );
}

describe('DialogProvider', () => {
  it('resolves true when the user confirms', async () => {
    render(
      <DialogProvider>
        <Harness />
      </DialogProvider>,
    );
    await userEvent.click(screen.getByRole('button', { name: 'Ask confirm' }));
    expect(screen.getByText('Remove item?')).toBeInTheDocument();
    expect(screen.getByText('This cannot be undone.')).toBeInTheDocument();
    await userEvent.click(screen.getByRole('button', { name: 'Remove' }));
    expect(screen.getByTestId('result')).toHaveTextContent('confirmed');
  });

  it('resolves false when the user cancels', async () => {
    render(
      <DialogProvider>
        <Harness />
      </DialogProvider>,
    );
    await userEvent.click(screen.getByRole('button', { name: 'Ask confirm' }));
    await userEvent.click(screen.getByRole('button', { name: 'Cancel' }));
    expect(screen.getByTestId('result')).toHaveTextContent('cancelled');
  });

  it('returns the entered text from prompt and null on cancel', async () => {
    render(
      <DialogProvider>
        <Harness />
      </DialogProvider>,
    );
    await userEvent.click(screen.getByRole('button', { name: 'Ask prompt' }));
    await userEvent.type(screen.getByLabelText('Reason'), 'Moved away');
    await userEvent.click(screen.getByRole('button', { name: 'Send request' }));
    expect(screen.getByTestId('result')).toHaveTextContent('reason:Moved away');

    await userEvent.click(screen.getByRole('button', { name: 'Ask prompt' }));
    await userEvent.click(screen.getByRole('button', { name: 'Cancel' }));
    expect(screen.getByTestId('result')).toHaveTextContent('dismissed');
  });
});
