// -------------------------------------------------------------------------------------
// A multi-line text box that grows with what is typed, so everything written can be seen
// without scrolling inside the box (Paul, 4 Dec 2026). Uses react-textarea-autosize rather than
// our own resizing code. Keeps the design system's look (tec-input app-textarea) and starts at
// three lines; it never shrinks below that, so an empty box still looks like a place to write.
// -------------------------------------------------------------------------------------
import TextareaAutosize, { type TextareaAutosizeProps } from 'react-textarea-autosize';

export function AutoText({ className, minRows = 3, ...rest }: TextareaAutosizeProps) {
  return <TextareaAutosize className={`tec-input app-textarea${className ? ` ${className}` : ''}`} minRows={minRows} {...rest} />;
}
