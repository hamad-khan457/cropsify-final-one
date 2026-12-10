const nodemailer = require('nodemailer');

// Only add auth when credentials are actually provided (MailHog needs no auth)
const _auth = process.env.SMTP_USER
  ? { user: process.env.SMTP_USER, pass: process.env.SMTP_PASS }
  : undefined;

const _port = parseInt(process.env.SMTP_PORT || '1025');

const transporter = nodemailer.createTransport({
  pool:           true,   // keep connections alive — prevents first-email delay
  maxConnections: 3,
  host:   process.env.SMTP_HOST || 'localhost',
  port:   _port,
  secure: _port === 465,          // true only for port 465 (SSL); 587 uses STARTTLS
  auth:   _auth,
  tls: { rejectUnauthorized: false },
});

const FROM = process.env.EMAIL_FROM || process.env.SMTP_FROM || 'noreply@cropsify.pk';

// Pre-warm SMTP connection so the first sendMail call is instant
transporter.verify()
  .then(() => console.log('[Email] SMTP connection ready'))
  .catch((err) => console.error('[Email] SMTP connection warning:', err.message));

/**
 * @param {string} to    recipient address
 * @param {string} otp   the 6-digit code -- MUST be the code, not the name
 * @param {string} [name] optional greeting
 *
 * Note the argument order: callers previously passed (to, name, code), which
 * JavaScript accepted silently and mailed the user's name as their OTP.
 */
async function sendOtpEmail(to, otp, name) {
  const expiresMinutes = parseInt(process.env.OTP_EXPIRES_MINUTES || '3', 10);
  await transporter.sendMail({
    from: FROM,
    to,
    subject: 'Cropsify — Verify Your Account',
    html: `
      <h2>Cropsify Account Verification</h2>
      ${name ? `<p>Hello ${name},</p>` : ''}
      <p>Your one-time verification code is:</p>
      <h1 style="letter-spacing:8px;">${otp}</h1>
      <p>This code expires in <strong>${expiresMinutes} minutes</strong>.</p>
      <p>If you did not request this, ignore this email.</p>
    `,
  });
}

async function sendPasswordResetEmail(to, resetLink) {
  // Read the real window rather than hardcoding it -- the two drifted apart and
  // the email was promising 15 minutes for a 30-minute token. The fallback must
  // match RESET_EXPIRES_MINUTES in auth.service.js.
  const validMinutes = parseInt(process.env.PASSWORD_RESET_EXPIRES_MINUTES || '15', 10);
  await transporter.sendMail({
    from: FROM,
    to,
    subject: 'Cropsify — Reset Your Password',
    html: `
      <h2>Cropsify Password Reset</h2>
      <p>Click the button below to choose a new password.</p>
      <p><a href="${resetLink}" style="display:inline-block;padding:12px 24px;background:#2d6a4f;color:#fff;border-radius:6px;text-decoration:none;">Reset Password</a></p>
      <p>This link works <strong>once</strong> and expires in <strong>${validMinutes} minutes</strong>.</p>
      <p style="color:#666;font-size:12px;">If the button does not work, paste this into your browser:<br>${resetLink}</p>
      <p>If you did not request a reset, ignore this email.</p>
    `,
  });
}

async function sendPasswordResetOtpEmail(to, otp) {
  // A reset code lives for the password-reset window (auth.service.js), not the
  // 3-minute sign-up OTP window.
  const validMinutes = parseInt(process.env.PASSWORD_RESET_EXPIRES_MINUTES || '15', 10);
  await transporter.sendMail({
    from: FROM,
    to,
    subject: 'Cropsify — Password Reset Code',
    html: `
      <h2>Cropsify Password Reset</h2>
      <p>Your password reset code is:</p>
      <h1 style="letter-spacing:8px;color:#2E7D32;">${otp}</h1>
      <p>This code expires in <strong>${validMinutes} minutes</strong>. Do not share it with anyone.</p>
      <p>If you did not request a password reset, ignore this email.</p>
    `,
  });
}

/** Names come from users; never let one become markup in someone's inbox. */
const escapeHtml = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({
  '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;',
}[c]));

/**
 * The manager invitation, as subject + HTML + plain text. Pure, so the wording
 * can be tested without sending anything.
 *
 * Kept short on purpose: who invited them, to which parcel, and how joining
 * works — registering as a Manager with *this* address links the account to the
 * parcel automatically. The details (the parcel's boundary, location and budget,
 * the steps, the app download) are on the page the button opens,
 * GET /invite/:token (managers/invite.page.js).
 */
function buildManagerInviteEmail({ to, link, inviterName, parcelName, validDays }) {
  const who = escapeHtml(inviterName);
  const parcel = escapeHtml(parcelName);
  const address = escapeHtml(to);
  const href = escapeHtml(link);
  return {
    subject: `${inviterName} has invited you to manage ${parcelName} on Cropsify`,
    html: `
      <h2>You have been invited to Cropsify</h2>
      <p><strong>${who}</strong> has invited you to manage <strong>${parcel}</strong> as a farm Manager.</p>
      <p><a href="${href}" style="display:inline-block;padding:12px 24px;background:#2d6a4f;color:#fff;border-radius:6px;text-decoration:none;">View invitation</a></p>
      <p><strong>To accept:</strong> install the Cropsify app and register as a <strong>Manager</strong>
         using this email address (<strong>${address}</strong>). You will be linked to the parcel
         automatically.</p>
      <p>This invitation expires in <strong>${validDays} days</strong>.</p>
      <p style="color:#666;font-size:12px;">If the button does not work, open this link:<br>${href}</p>
      <p style="color:#666;font-size:12px;">Not expecting this? You can ignore this email.</p>
    `,
    text: [
      `${inviterName} has invited you to manage ${parcelName} on Cropsify as a farm Manager.`,
      '',
      `To accept: install the Cropsify app and register as a Manager using this email address (${to}).`,
      'You will be linked to the parcel automatically.',
      '',
      `Invitation: ${link}`,
      `It expires in ${validDays} days.`,
    ].join('\n'),
  };
}

async function sendManagerInviteEmail(to, details) {
  const { subject, html, text } = buildManagerInviteEmail({ to, ...details });
  await transporter.sendMail({ from: FROM, to, subject, html, text });
}

/** 14:05 in Pakistan time, for the digest's list. */
const pktTime = (d) => new Date(d).toLocaleTimeString('en-GB', {
  hour: '2-digit', minute: '2-digit', timeZone: 'Asia/Karachi',
});

/**
 * The 7 PM daily summary: what happened today, grouped, with the latest items.
 * Pure, so the wording can be tested without sending anything.
 *
 * @param {{ name, date, groups: Array<{label, count}>, items: Array<{title, body, created_at}>,
 *           total, unread }} digest
 */
function buildDigestEmail({ name, date, groups, items, total, unread }) {
  const who = escapeHtml(name || 'there');
  const day = new Date(`${date}T12:00:00Z`).toLocaleDateString('en-GB', {
    weekday: 'long', day: 'numeric', month: 'long', timeZone: 'Asia/Karachi',
  });
  const groupLine = groups.map((g) => `${g.count} ${escapeHtml(g.label)}`).join(' · ');
  const rows = items.map((i) => `
        <tr>
          <td style="padding:6px 10px 6px 0;color:#666;font-size:12px;vertical-align:top;white-space:nowrap;">${pktTime(i.created_at)}</td>
          <td style="padding:6px 0;font-size:14px;"><strong>${escapeHtml(i.title)}</strong>${
            i.body ? `<br><span style="color:#666;font-size:12px;">${escapeHtml(i.body)}</span>` : ''}</td>
        </tr>`).join('');
  const more = total > items.length ? total - items.length : 0;

  return {
    subject: `Cropsify — your farm today: ${total} update${total === 1 ? '' : 's'}`,
    html: `
      <h2>Your farm today</h2>
      <p>Hello ${who}, here is what happened on ${escapeHtml(day)}.</p>
      <p style="font-size:15px;"><strong>${groupLine}</strong></p>
      <table style="border-collapse:collapse;">${rows}</table>
      ${more ? `<p style="color:#666;font-size:12px;">…and ${more} more in the app.</p>` : ''}
      <p>${unread > 0
        ? `You have <strong>${unread} unread</strong> notification${unread === 1 ? '' : 's'} — open Cropsify to see them.`
        : 'You are all caught up.'}</p>
      <p style="color:#666;font-size:12px;">You get this summary at 7 PM on days with something new.
         Turn it off in the app: Profile → Notifications → Email.</p>
    `,
    text: [
      `Your farm today (${day})`,
      groups.map((g) => `${g.count} ${g.label}`).join(' · '),
      '',
      ...items.map((i) => `${pktTime(i.created_at)}  ${i.title}${i.body ? ` — ${i.body}` : ''}`),
      ...(more ? [`…and ${more} more in the app.`] : []),
      '',
      unread > 0 ? `${unread} unread — open Cropsify to see them.` : 'You are all caught up.',
      'Turn this off in the app: Profile → Notifications → Email.',
    ].join('\n'),
  };
}

async function sendDigestEmail(to, digest) {
  const { subject, html, text } = buildDigestEmail(digest);
  await transporter.sendMail({ from: FROM, to, subject, html, text });
}

/** The team's reply on a support request — a copy of what is already in the app. */
function buildSupportReplyEmail({ name, ref, subject, reply }) {
  const who = name ? escapeHtml(name.split(' ')[0]) : 'there';
  return {
    subject: `Cropsify support — re: ${subject} (#${ref})`,
    html: `
      <p>Hello ${who},</p>
      <p>We have replied to your request <strong>#${escapeHtml(String(ref))} — ${escapeHtml(subject)}</strong>:</p>
      <blockquote style="border-left:3px solid #2f5d3a;margin:12px 0;padding:4px 12px;color:#333;white-space:pre-wrap;">${escapeHtml(reply)}</blockquote>
      <p>To answer, open Cropsify → Menu → Help &amp; support → Your requests.</p>
      <p style="color:#666;font-size:12px;">Cropsify support</p>
    `,
    text: [
      `Hello ${name ? name.split(' ')[0] : 'there'},`,
      '',
      `We have replied to your request #${ref} — ${subject}:`,
      '',
      reply,
      '',
      'To answer, open Cropsify → Menu → Help & support → Your requests.',
    ].join('\n'),
  };
}

async function sendSupportReplyEmail(to, details) {
  const { subject, html, text } = buildSupportReplyEmail(details);
  await transporter.sendMail({ from: FROM, to, subject, html, text });
}

/**
 * Support writes to a manager or landowner about a payout that is stuck — no
 * payout account yet, a payout that failed, money that did not arrive. The
 * message is the admin's own words, so it is escaped.
 */
function buildPayoutIssueEmail({ name, ref, amountPkr, message }) {
  const who = name ? name.split(' ')[0] : 'there';
  const amount = `Rs ${Number(amountPkr || 0).toLocaleString('en-US', { maximumFractionDigits: 2 })}`;
  return {
    subject: `Cropsify — about your ${amount} payment (${ref})`,
    html: `
      <p>Hello ${escapeHtml(who)},</p>
      <p>This is Cropsify support, about the payment <strong>${escapeHtml(ref)}</strong> of <strong>${escapeHtml(amount)}</strong>:</p>
      <blockquote style="border-left:3px solid #2f5d3a;margin:12px 0;padding:4px 12px;color:#333;white-space:pre-wrap;">${escapeHtml(message)}</blockquote>
      <p>You can see the payment in the Cropsify app. To reach us, reply to this email or open Menu → Help &amp; support.</p>
      <p style="color:#666;font-size:12px;">Cropsify support</p>
    `,
    text: [
      `Hello ${who},`,
      '',
      `This is Cropsify support, about the payment ${ref} of ${amount}:`,
      '',
      message,
      '',
      'You can see the payment in the Cropsify app. To reach us, reply to this email or open Menu → Help & support.',
    ].join('\n'),
  };
}

async function sendPayoutIssueEmail(to, details) {
  const { subject, html, text } = buildPayoutIssueEmail(details);
  await transporter.sendMail({ from: FROM, to, subject, html, text });
}

/** The code that proves the user can read the address they are moving to. */
async function sendEmailChangeOtpEmail(to, otp, name) {
  const expiresMinutes = parseInt(process.env.OTP_EXPIRES_MINUTES || '3', 10);
  await transporter.sendMail({
    from: FROM,
    to,
    subject: 'Cropsify — Confirm your new email',
    html: `
      <h2>Confirm your new email</h2>
      ${name ? `<p>Hello ${escapeHtml(name.split(' ')[0])},</p>` : ''}
      <p>Enter this code in Cropsify to move your account to this address:</p>
      <h1 style="letter-spacing:8px;">${otp}</h1>
      <p>This code expires in <strong>${expiresMinutes} minutes</strong>.</p>
      <p>If you did not ask for this, ignore this email — nothing changes.</p>
    `,
  });
}

/** Sent to the old address once the change is done, so a takeover is noticed. */
async function sendEmailChangedNotice(to, newEmail, name) {
  await transporter.sendMail({
    from: FROM,
    to,
    subject: 'Cropsify — Your email was changed',
    html: `
      ${name ? `<p>Hello ${escapeHtml(name.split(' ')[0])},</p>` : ''}
      <p>The email on your Cropsify account is now <strong>${escapeHtml(newEmail)}</strong>.
         This address will no longer receive messages from Cropsify.</p>
      <p>If you did not make this change, contact Cropsify support straight away.</p>
    `,
  });
}

/**
 * FR10.7: the user is told when an admin suspends or restores their account,
 * and why. The reason is the admin's own words, so it is escaped.
 */
function buildAccountStatusEmail({ name, isActive, reason }) {
  const greeting = name ? `<p>Hello ${escapeHtml(name.split(' ')[0])},</p>` : '';
  const body = isActive
    ? `<p>Your Cropsify account has been <strong>reactivated</strong>. You can sign in again.</p>`
    : `<p>Your Cropsify account has been <strong>deactivated</strong> by an administrator.
         You have been signed out of every device and cannot sign in until it is reactivated.</p>`;
  return {
    subject: isActive ? 'Cropsify — Your account was reactivated' : 'Cropsify — Your account was deactivated',
    html: `
      ${greeting}
      ${body}
      <p><strong>Reason:</strong> ${escapeHtml(reason)}</p>
      <p>If you think this is a mistake, reply to this email or contact Cropsify support.</p>
    `,
  };
}

async function sendAccountStatusEmail(to, details) {
  const { subject, html } = buildAccountStatusEmail(details);
  await transporter.sendMail({ from: FROM, to, subject, html });
}

const pkr = (n) => `PKR ${Math.round(Number(n) || 0).toLocaleString('en-PK')}`;

/**
 * The landowner's expense report (FR7.5): totals in the body, every row in the
 * attached CSV, and a link to each receipt. Pure apart from the attachment, so
 * the wording can be tested without sending anything.
 */
function buildFinanceReportEmail({ name, scope, season, from, to, count, format = 'csv',
                                   approvedPkr, pendingPkr, rejectedPkr, receipts = [] }) {
  const who = name ? escapeHtml(name.split(' ')[0]) : 'there';
  const kind = format === 'pdf' ? 'a PDF' : 'a CSV';
  const period = [
    season ? `Season ${season}` : null,
    from || to ? `${from ? from.slice(0, 10) : 'start'} to ${to ? to.slice(0, 10) : 'today'}` : null,
  ].filter(Boolean).join(', ') || 'All dates';
  const receiptRows = receipts.map((r) => `
        <li><a href="${escapeHtml(r.url)}">${escapeHtml(r.date)} · ${escapeHtml(r.parcel)} · ${escapeHtml(r.category)} · ${pkr(r.amountPkr)}</a></li>`).join('');

  return {
    subject: `Cropsify — expense report: ${scope}`,
    html: `
      <p>Hello ${who},</p>
      <p>Your expense report for <strong>${escapeHtml(scope)}</strong> (${escapeHtml(period)}) is attached as ${kind} file.</p>
      <table style="border-collapse:collapse;font-size:14px;">
        <tr><td style="padding:4px 16px 4px 0;">Expenses</td><td><strong>${count}</strong></td></tr>
        <tr><td style="padding:4px 16px 4px 0;">Approved</td><td><strong>${pkr(approvedPkr)}</strong></td></tr>
        <tr><td style="padding:4px 16px 4px 0;">Awaiting approval</td><td>${pkr(pendingPkr)}</td></tr>
        <tr><td style="padding:4px 16px 4px 0;">Rejected</td><td>${pkr(rejectedPkr)}</td></tr>
      </table>
      ${receipts.length ? `<p><strong>Receipts</strong></p><ul>${receiptRows}</ul>
      <p style="color:#666;font-size:12px;">Receipt links work for 30 days, and only while you still own the parcel.
         Do not forward this email: anyone with a link can open that receipt.</p>` : ''}
    `,
    text: [
      `Hello ${name ? name.split(' ')[0] : 'there'},`,
      '',
      `Your expense report for ${scope} (${period}) is attached as ${kind} file.`,
      '',
      `Expenses: ${count}`,
      `Approved: ${pkr(approvedPkr)}`,
      `Awaiting approval: ${pkr(pendingPkr)}`,
      `Rejected: ${pkr(rejectedPkr)}`,
      ...(receipts.length ? ['', 'Receipts:',
        ...receipts.map((r) => `${r.date} · ${r.parcel} · ${r.category} · ${pkr(r.amountPkr)}: ${r.url}`)] : []),
    ].join('\n'),
  };
}

async function sendFinanceReportEmail(to, { attachment, ...details }) {
  const format = attachment.contentType === 'application/pdf' ? 'pdf' : 'csv';
  const { subject, html, text } = buildFinanceReportEmail({ ...details, format });
  await transporter.sendMail({
    from: FROM, to, subject, html, text,
    attachments: [{
      filename: attachment.filename, content: attachment.content, contentType: attachment.contentType,
    }],
  });
}

/** For the admin panel's integration check: does the SMTP server accept us? */
async function verifySmtp() {
  await transporter.verify();
}

/**
 * A scheduled admin report (FR10.5): the dataset as an attachment and one line
 * saying what it covers. The recipients are the addresses the admin entered.
 */
function buildAdminReportEmail({ label, from, to, rowCount }) {
  const period = `${from.slice(0, 10)} to ${to.slice(0, 10)}`;
  return {
    subject: `Cropsify — ${label} report, ${period}`,
    html: `
      <p>The scheduled <strong>${escapeHtml(label)}</strong> report for ${escapeHtml(period)} is attached
         (${rowCount} row${rowCount === 1 ? '' : 's'}).</p>
      <p style="color:#666;font-size:12px;">Sent because an administrator scheduled it in the Cropsify admin panel.
         CNIC numbers are masked in every export.</p>
    `,
    text: `The scheduled ${label} report for ${period} is attached (${rowCount} rows).`,
  };
}

async function sendAdminReportEmail(recipients, { attachment, ...details }) {
  const { subject, html, text } = buildAdminReportEmail(details);
  await transporter.sendMail({
    from: FROM, to: recipients.join(', '), subject, html, text,
    attachments: [{ filename: attachment.filename, content: attachment.content,
      contentType: attachment.contentType }],
  });
}

module.exports = {
  verifySmtp, buildAdminReportEmail, sendAdminReportEmail,
  buildFinanceReportEmail, sendFinanceReportEmail,
  buildAccountStatusEmail, sendAccountStatusEmail,
  sendEmailChangeOtpEmail, sendEmailChangedNotice,
  buildSupportReplyEmail, sendSupportReplyEmail,
  buildPayoutIssueEmail, sendPayoutIssueEmail,
  sendOtpEmail, sendPasswordResetEmail, sendPasswordResetOtpEmail, sendManagerInviteEmail,
  buildManagerInviteEmail, buildDigestEmail, sendDigestEmail, escapeHtml,
};