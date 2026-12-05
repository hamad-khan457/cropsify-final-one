export default function Pagination({ pagination, onPageChange }) {
  if (!pagination || pagination.pages <= 1) return null;
  const { page, pages, total, limit } = pagination;

  const from = (page - 1) * limit + 1;
  const to   = Math.min(page * limit, total);

  return (
    <div className="flex flex-wrap items-center justify-between gap-3 py-3.5">
      <p className="text-[0.7813rem] text-muted">
        Page {page} of {pages} · showing {from}–{to} of {total}
      </p>
      <div className="flex flex-wrap items-center gap-1.5">
        <PagBtn onClick={() => onPageChange(page - 1)} disabled={page <= 1}>Previous</PagBtn>
        {pageNumbers(page, pages).map((p, i) =>
          p === '…' ? (
            <span key={`ellipsis-${i}`} className="px-1.5 text-gray-400">…</span>
          ) : (
            <PagBtn key={p} onClick={() => onPageChange(p)} active={p === page}>
              {p}
            </PagBtn>
          ),
        )}
        <PagBtn onClick={() => onPageChange(page + 1)} disabled={page >= pages}>Next</PagBtn>
      </div>
    </div>
  );
}

function PagBtn({ children, onClick, disabled, active }) {
  return (
    <button
      onClick={onClick}
      disabled={disabled}
      aria-current={active ? 'page' : undefined}
      className={`h-10 min-w-10 px-3.5 rounded-xl border text-[0.8rem] font-semibold transition
        disabled:border-line-soft disabled:bg-transparent disabled:text-gray-400 disabled:cursor-not-allowed ${
        active
          ? 'bg-forest border-forest text-white shadow-green'
          : 'bg-paper border-line text-ink hover:bg-sage-soft hover:border-sage-soft hover:text-forest'
      }`}
    >
      {children}
    </button>
  );
}

function pageNumbers(current, total) {
  if (total <= 7) return Array.from({ length: total }, (_, i) => i + 1);
  if (current <= 4) return [1, 2, 3, 4, 5, '…', total];
  if (current >= total - 3) return [1, '…', total - 4, total - 3, total - 2, total - 1, total];
  return [1, '…', current - 1, current, current + 1, '…', total];
}
