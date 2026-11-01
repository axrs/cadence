-- The data of the dev database only. A production database does not get it.
-- Flyway applies a file that starts with R__ again each time that the file changes.
INSERT OR IGNORE INTO notes (note_id, title, body)
VALUES ('nte_1', 'Welcome', 'This note comes from dev_data.');
