-- Follow a Feedback pull request past "open": its review label and when it merged or closed.
ALTER TABLE "FeatureRequest" ADD COLUMN "review" TEXT;
ALTER TABLE "FeatureRequest" ADD COLUMN "resolvedAt" TIMESTAMP(3);
