ALTER TABLE "Task" ADD COLUMN "externalKey" TEXT;

CREATE UNIQUE INDEX "Task_userId_externalKey_key" ON "Task"("userId", "externalKey");

CREATE TABLE "IngestToken" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "tokenHash" TEXT NOT NULL,
    "label" TEXT NOT NULL DEFAULT 'meeting-follow-through',
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "lastUsedAt" TIMESTAMP(3),
    "revokedAt" TIMESTAMP(3),

    CONSTRAINT "IngestToken_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "IngestToken_tokenHash_key" ON "IngestToken"("tokenHash");
CREATE INDEX "IngestToken_userId_idx" ON "IngestToken"("userId");

ALTER TABLE "IngestToken" ADD CONSTRAINT "IngestToken_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
