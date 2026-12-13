-- Where tasks from an integration land, and how far out their deadline is.
ALTER TABLE "IntegrationConnection" ADD COLUMN "defaultBucketId" TEXT;
ALTER TABLE "IntegrationConnection" ADD COLUMN "defaultDueDays" INTEGER;
ALTER TABLE "IntegrationConnection" ADD CONSTRAINT "IntegrationConnection_defaultBucketId_fkey"
  FOREIGN KEY ("defaultBucketId") REFERENCES "Bucket"("id") ON DELETE SET NULL ON UPDATE CASCADE;
