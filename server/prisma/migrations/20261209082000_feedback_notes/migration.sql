-- Feedback can exist without a task on the board.
ALTER TABLE "FeatureRequest" ALTER COLUMN "taskId" DROP NOT NULL;

ALTER TABLE "FeatureRequest" ADD COLUMN "title" TEXT NOT NULL DEFAULT '';

UPDATE "FeatureRequest" AS fr
SET "title" = t."title"
FROM "Task" AS t
WHERE fr."taskId" = t."id" AND fr."title" = '';
