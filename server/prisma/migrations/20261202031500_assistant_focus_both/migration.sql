-- Default Focus is Both so Talk can answer questions, not only capture tasks.
ALTER TABLE "UserPreferences" ALTER COLUMN "assistantFocus" SET DEFAULT 'both';
UPDATE "UserPreferences" SET "assistantFocus" = 'both' WHERE "assistantFocus" = 'task';
