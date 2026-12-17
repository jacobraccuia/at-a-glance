-- Prep: research for one task, on request. Short is quick help; full is A-to-Z steps.
CREATE TYPE "PrepMode" AS ENUM ('short', 'full');
CREATE TYPE "PrepStatus" AS ENUM ('running', 'done', 'failed');

CREATE TABLE "TaskPrep" (
    "id" TEXT NOT NULL,
    "taskId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "mode" "PrepMode" NOT NULL,
    "status" "PrepStatus" NOT NULL DEFAULT 'running',
    "context" TEXT,
    "result" JSONB,
    "error" TEXT,
    "modelId" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "TaskPrep_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "TaskPrep_taskId_mode_key" ON "TaskPrep"("taskId", "mode");
CREATE INDEX "TaskPrep_userId_idx" ON "TaskPrep"("userId");

ALTER TABLE "TaskPrep" ADD CONSTRAINT "TaskPrep_taskId_fkey" FOREIGN KEY ("taskId") REFERENCES "Task"("id") ON DELETE CASCADE ON UPDATE CASCADE;
