import { useEffect } from 'react';
import { createPortal } from 'react-dom';

/**
 * Rendered into <body> through a portal, not where it is used. A `fixed` element
 * inside an ancestor with a transform or filter (a card's hover lift, the hero's
 * actions) is positioned and clipped by that ancestor, and hovering the backdrop
 * would hover the card too: the dialog then flickers between the card and the
 * screen. React context and events still flow as if it were rendered in place.
 */
export default function Modal({ open, onClose, title, children, size = 'md' }) {
  useEffect(() => {
    if (!open) return;
    const handler = (e) => e.key === 'Escape' && onClose();
    document.addEventListener('keydown', handler);
    return () => document.removeEventListener('keydown', handler);
  }, [open, onClose]);

  if (!open) return null;

  const widths = { sm: 'max-w-sm', md: 'max-w-lg', lg: 'max-w-2xl', xl: 'max-w-4xl' };

  return createPortal(
    <div className="fixed inset-0 z-50 flex items-center justify-center p-4">
      <div className="absolute inset-0 bg-ink/40 backdrop-blur-[2px]" onClick={onClose} />
      <div
        role="dialog"
        aria-modal="true"
        className={`relative bg-paper text-ink rounded-[28px] border border-line shadow-modal w-full ${widths[size]} max-h-[90vh] flex flex-col overflow-hidden`}
      >
        {title && (
          <div className="flex items-center justify-between gap-4 px-7 py-5 bg-gradient-to-r from-[#EEF6EF] via-[#F6FAF6] to-paper border-b-[1.5px] border-line-soft">
            <h2 className="flex items-center gap-3 font-serif text-[1.4rem] leading-tight text-forest-deep">
              <span aria-hidden="true" className="w-2.5 h-7 rounded-full bg-gradient-to-b from-[#2E8B57] to-forest-deep" />
              {title}
            </h2>
            <button
              onClick={onClose}
              aria-label="Close"
              className="w-10 h-10 inline-flex items-center justify-center rounded-xl bg-paper border border-line text-muted hover:bg-sage-soft hover:text-forest transition"
            >
              <CloseIcon className="w-5 h-5" />
            </button>
          </div>
        )}
        <div className="overflow-y-auto flex-1 px-7 py-6">{children}</div>
      </div>
    </div>,
    document.body,
  );
}

function CloseIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.7}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M6 18L18 6M6 6l12 12" />
    </svg>
  );
}
