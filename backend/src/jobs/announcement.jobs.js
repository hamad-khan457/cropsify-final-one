/**
 * FR10.14: push an announcement when its window opens.
 *
 * One published to start now is pushed by the publish request itself; this
 * catches the ones scheduled for later. Safe to run twice — the repository
 * claims each announcement (pushed_at) in the statement that selects it.
 */
const announcements = require('../modules/announcements/announcement.service');

const pushStartedAnnouncements = () => announcements.pushDue();

module.exports = { pushStartedAnnouncements };
