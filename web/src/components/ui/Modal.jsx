import { useEffect } from 'react';

export default function Modal({ open, onClose, title, children, size = 'md' }) {
  useEffect(() => {
    if (!open) return;
    const handler = (e) => e.key === 'Escape' && onClose();
    document.addEventListener('keydown', handler);
    return () => document.removeEventListener('keydown', handler);
  }, [open, onClose]);

  if (!open) return null;

  const widths = { sm: 'max-w-sm', md: 'max-w-lg', lg: 'max-w-2xl', xl: 'max-w-4xl' };

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center p-4">
      <div className="absolute inset-0 bg-ink/40 backdrop-blur-[2px]" onClick={onClose} />
      <div
        role="dialog"
        aria-modal="true"
        className={`relative bg-paper rounded-card shadow-modal w-full ${widths[size]} max-h-[90vh] flex flex-col overflow-hidden`}
      >
        {title && (
          <div className="flex items-center justify-between gap-4 px-6 pt-5 pb-4 border-b border-line-soft">
            <h2 className="font-serif text-[1.25rem] leading-tight text-ink">{title}</h2>
            <button
              onClick={onClose}
              aria-label="Close"
              className="w-9 h-9 inline-flex items-center justify-center rounded-full bg-mint-field text-muted hover:bg-sage-soft hover:text-forest transition"
            >
              <CloseIcon className="w-5 h-5" />
            </button>
          </div>
        )}
        <div className="overflow-y-auto flex-1 px-6 py-5">{children}</div>
      </div>
    </div>
  );
}

function CloseIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.7}>
      <path strokeLinecap="round" strokeLinejoin="round" d="M6 18L18 6M6 6l12 12" />
    </svg>
  );
}
