import { useState } from 'react';
import { Outlet } from 'react-router-dom';
import Sidebar from './Sidebar';
import Header, { usePageMeta } from './Header';
import PageHeader from '../ui/PageHeader';

// Pages that draw their own <h1>. Every other page gets a title from the
// layout, because the header now carries only the breadcrumb.
const OWN_HEADING = new Set([
  '/', '/users', '/moderation', '/settings',
  '/audit-log', '/financial-oversight', '/reports', '/support', '/task-insights',
  '/manager-salary-scale', '/payouts', '/agent-runs', '/crop-pipeline', '/training-data', '/market-prices', '/knowledge-base', '/profile',
]);

export default function AdminLayout() {
  const [sidebarOpen, setSidebarOpen] = useState(false);
  const { path, title } = usePageMeta();

  return (
    <div className="flex h-[100dvh] overflow-hidden bg-sand">
      <Sidebar open={sidebarOpen} onClose={() => setSidebarOpen(false)} />

      <div className="flex-1 flex flex-col min-w-0 overflow-hidden">
        <Header onMenuClick={() => setSidebarOpen(true)} />
        <main className="flex-1 overflow-y-auto overscroll-contain scrollbar-light">
          <div className="w-full px-4 sm:px-10 pt-8 sm:pt-10 pb-16">
            {!OWN_HEADING.has(path) && (
              <div className="mb-8">
                <PageHeader title={title} />
              </div>
            )}
            <Outlet />
          </div>
        </main>
      </div>
    </div>
  );
}
