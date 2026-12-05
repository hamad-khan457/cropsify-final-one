import { BrowserRouter, Routes, Route, Navigate } from 'react-router-dom';
import { Toaster } from 'react-hot-toast';
import { AuthProvider } from './context/AuthContext';
import ProtectedRoute from './components/ProtectedRoute';
import AdminLayout from './components/layout/AdminLayout';
import Login from './pages/Login';
import ResetPassword from './pages/ResetPassword';
import Dashboard from './pages/Dashboard';
import Users from './pages/Users';
import Profile from './pages/Profile';
import TaskInsights from './pages/TaskInsights';
import FinancialOversight from './pages/FinancialOversight';
import ManagerSalaryScale from './pages/ManagerSalaryScale';
import Payouts from './pages/Payouts';
import AgentRuns from './pages/AgentRuns';
import CropPipeline from './pages/CropPipeline';
import TrainingData from './pages/TrainingData';
import MarketPrices from './pages/MarketPrices';
import KnowledgeBase from './pages/KnowledgeBase';
import Support from './pages/Support';
import AuditLog from './pages/AuditLog';
import Moderation from './pages/Moderation';
import Settings from './pages/Settings';
import ReportSchedules from './pages/ReportSchedules';

export default function App() {
  return (
    <AuthProvider>
      <BrowserRouter>
        <Routes>
          <Route path="/login" element={<Login />} />
          {/* Target of the password-reset link emailed by the backend
              (FRONTEND_URL/reset-password?token=...). Public by design. */}
          <Route path="/reset-password" element={<ResetPassword />} />
          <Route element={<ProtectedRoute />}>
            <Route element={<AdminLayout />}>
              <Route index element={<Dashboard />} />
              <Route path="users"   element={<Users />} />
              {/* Crop recommendation microservice */}
              <Route path="task-insights"  element={<TaskInsights />} />
              <Route path="financial-oversight" element={<FinancialOversight />} />
              <Route path="manager-salary-scale" element={<ManagerSalaryScale />} />
              <Route path="payouts" element={<Payouts />} />
              <Route path="agent-runs" element={<AgentRuns />} />
              <Route path="support" element={<Support />} />
              <Route path="audit-log" element={<AuditLog />} />
              <Route path="moderation" element={<Moderation />} />
              <Route path="reports" element={<ReportSchedules />} />
              <Route path="settings" element={<Settings />} />
              <Route path="crop-pipeline"  element={<CropPipeline />} />
              <Route path="training-data"  element={<TrainingData />} />
              <Route path="market-prices"  element={<MarketPrices />} />
              <Route path="knowledge-base" element={<KnowledgeBase />} />
              <Route path="profile" element={<Profile />} />
            </Route>
          </Route>
          <Route path="*" element={<Navigate to="/" replace />} />
        </Routes>
      </BrowserRouter>
      <Toaster
        position="top-right"
        toastOptions={{
          duration: 4000,
          style: {
            fontSize: '14px',
            borderRadius: '14px',
            background: '#FFFFFF',
            color: '#14241A',
            border: '1px solid #E3ECE3',
            boxShadow: '0 1px 2px rgba(20,36,26,0.04), 0 8px 24px rgba(20,36,26,0.08)',
            fontFamily: 'Lexend, system-ui, sans-serif',
          },
          success: { iconTheme: { primary: '#1E6B3F', secondary: '#FFFFFF' } },
          error:   { iconTheme: { primary: '#9E3A28', secondary: '#FFFFFF' } },
        }}
      />
    </AuthProvider>
  );
}