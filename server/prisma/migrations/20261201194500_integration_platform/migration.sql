-- CreateEnum
CREATE TYPE "OrgRole" AS ENUM ('admin', 'member');

-- CreateEnum
CREATE TYPE "ConnectionMode" AS ENUM ('off', 'shadow', 'live');

-- CreateEnum
CREATE TYPE "PublicationMode" AS ENUM ('review', 'automatic');

-- CreateEnum
CREATE TYPE "ProcessingState" AS ENUM ('received', 'waiting_for_content', 'queued', 'processing', 'processed', 'needs_review', 'retry_scheduled', 'failed', 'excluded');

-- CreateEnum
CREATE TYPE "CandidateGroup" AS ENUM ('my_actions', 'waiting', 'needs_review', 'completed');

-- CreateEnum
CREATE TYPE "CandidateStatus" AS ENUM ('open', 'done', 'dismissed');

-- CreateEnum
CREATE TYPE "PublicationOutcome" AS ENUM ('publish', 'review', 'keep_restricted', 'discard');

-- CreateTable
CREATE TABLE "Organization" (
    "id" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "ownerId" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "Organization_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "Membership" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "role" "OrgRole" NOT NULL DEFAULT 'member',
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "Membership_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "IntegrationConnection" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "organizationId" TEXT,
    "provider" TEXT NOT NULL,
    "enabled" BOOLEAN NOT NULL DEFAULT true,
    "mode" "ConnectionMode" NOT NULL DEFAULT 'off',
    "paused" BOOLEAN NOT NULL DEFAULT false,
    "apiKeyCiphertext" TEXT,
    "apiKeyIv" TEXT,
    "apiKeyTag" TEXT,
    "webhookSecretHash" TEXT,
    "health" TEXT NOT NULL DEFAULT 'unknown',
    "lastEventAt" TIMESTAMP(3),
    "lastSuccessAt" TIMESTAMP(3),
    "discoveryWatermark" TIMESTAMP(3),
    "discoveryCursor" TEXT,
    "monthlyBudgetUsd" DOUBLE PRECISION,
    "perMeetingBudgetUsd" DOUBLE PRECISION,
    "legacyWriterRetired" BOOLEAN NOT NULL DEFAULT false,
    "processingEnabled" BOOLEAN NOT NULL DEFAULT false,
    "automaticIngestion" BOOLEAN NOT NULL DEFAULT false,
    "allowSharedMeetings" BOOLEAN NOT NULL DEFAULT false,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "IntegrationConnection_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "SourcePolicy" (
    "id" TEXT NOT NULL,
    "connectionId" TEXT,
    "organizationId" TEXT,
    "publicationMode" "PublicationMode" NOT NULL DEFAULT 'review',
    "processingAllowed" BOOLEAN NOT NULL DEFAULT false,
    "automaticPublish" BOOLEAN NOT NULL DEFAULT false,
    "fieldRules" JSONB,
    "exclusionRules" JSONB,
    "selection" JSONB,
    "retentionDays" INTEGER,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "SourcePolicy_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "IdentityMapping" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "displayName" TEXT NOT NULL,
    "aliases" TEXT[] DEFAULT ARRAY[]::TEXT[],
    "verified" BOOLEAN NOT NULL DEFAULT true,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "IdentityMapping_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "SourceRecord" (
    "id" TEXT NOT NULL,
    "connectionId" TEXT NOT NULL,
    "providerObjectId" TEXT NOT NULL,
    "contentHash" TEXT,
    "processingState" "ProcessingState" NOT NULL DEFAULT 'received',
    "coverage" TEXT NOT NULL DEFAULT 'none',
    "exclusionState" TEXT,
    "sourceLink" TEXT,
    "startedAt" TIMESTAMP(3),
    "eligibleTitle" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "SourceRecord_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "IncomingEvent" (
    "id" TEXT NOT NULL,
    "connectionId" TEXT NOT NULL,
    "sourceId" TEXT,
    "providerEventId" TEXT NOT NULL,
    "eventType" TEXT NOT NULL,
    "outcome" TEXT NOT NULL DEFAULT 'accepted',
    "correlationId" TEXT,
    "receivedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "IncomingEvent_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "ProcessingJob" (
    "id" TEXT NOT NULL,
    "connectionId" TEXT NOT NULL,
    "sourceId" TEXT NOT NULL,
    "contentHash" TEXT,
    "pipelineVersion" TEXT NOT NULL,
    "promptVersion" TEXT,
    "attempts" INTEGER NOT NULL DEFAULT 0,
    "leaseOwner" TEXT,
    "leaseExpiresAt" TIMESTAMP(3),
    "nextRunAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "state" "ProcessingState" NOT NULL DEFAULT 'queued',
    "errorCategory" TEXT,
    "errorMessage" TEXT,
    "coverage" TEXT,
    "inputTokens" INTEGER NOT NULL DEFAULT 0,
    "outputTokens" INTEGER NOT NULL DEFAULT 0,
    "estimatedUsd" DOUBLE PRECISION NOT NULL DEFAULT 0,
    "modelId" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    "finishedAt" TIMESTAMP(3),

    CONSTRAINT "ProcessingJob_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "Candidate" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "sourceId" TEXT NOT NULL,
    "jobId" TEXT,
    "legacyExternalId" TEXT,
    "group" "CandidateGroup" NOT NULL DEFAULT 'needs_review',
    "status" "CandidateStatus" NOT NULL DEFAULT 'open',
    "title" TEXT NOT NULL,
    "nextStep" TEXT,
    "ownerName" TEXT,
    "personalOwner" TEXT,
    "ownershipConfidence" TEXT,
    "ownershipNote" TEXT,
    "collaborators" JSONB,
    "priority" TEXT,
    "priorityBasis" TEXT,
    "dueDate" TIMESTAMP(3),
    "dueText" TEXT,
    "deadlineType" TEXT,
    "dependencies" JSONB,
    "userNotes" TEXT,
    "publishedTitle" TEXT,
    "publishedNextStep" TEXT,
    "publishedContact" TEXT,
    "publishedDescription" TEXT,
    "evidence" JSONB,
    "legacyPayload" JSONB,
    "publicationOutcome" "PublicationOutcome" NOT NULL DEFAULT 'review',
    "reviewState" TEXT NOT NULL DEFAULT 'pending',
    "version" INTEGER NOT NULL DEFAULT 1,
    "fieldProvenance" JSONB,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "Candidate_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "TaskSourceLink" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "taskId" TEXT NOT NULL,
    "sourceId" TEXT NOT NULL,
    "candidateId" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "TaskSourceLink_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "PublicationAudit" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "candidateId" TEXT,
    "actor" TEXT NOT NULL,
    "field" TEXT NOT NULL,
    "oldValue" JSONB,
    "newValue" JSONB,
    "policyVersion" TEXT,
    "reason" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "PublicationAudit_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "IntegrationNotice" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "connectionId" TEXT,
    "kind" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "body" TEXT,
    "dedupeKey" TEXT NOT NULL,
    "seenAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "IntegrationNotice_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "LedgerImport" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "dryRun" BOOLEAN NOT NULL,
    "report" JSONB NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "LedgerImport_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "Membership_userId_idx" ON "Membership"("userId");

-- CreateIndex
CREATE UNIQUE INDEX "Membership_organizationId_userId_key" ON "Membership"("organizationId", "userId");

-- CreateIndex
CREATE UNIQUE INDEX "IntegrationConnection_webhookSecretHash_key" ON "IntegrationConnection"("webhookSecretHash");

-- CreateIndex
CREATE INDEX "IntegrationConnection_userId_provider_idx" ON "IntegrationConnection"("userId", "provider");

-- CreateIndex
CREATE INDEX "IntegrationConnection_organizationId_idx" ON "IntegrationConnection"("organizationId");

-- CreateIndex
CREATE INDEX "SourcePolicy_connectionId_idx" ON "SourcePolicy"("connectionId");

-- CreateIndex
CREATE INDEX "SourcePolicy_organizationId_idx" ON "SourcePolicy"("organizationId");

-- CreateIndex
CREATE INDEX "IdentityMapping_userId_idx" ON "IdentityMapping"("userId");

-- CreateIndex
CREATE UNIQUE INDEX "IdentityMapping_userId_displayName_key" ON "IdentityMapping"("userId", "displayName");

-- CreateIndex
CREATE INDEX "SourceRecord_connectionId_processingState_idx" ON "SourceRecord"("connectionId", "processingState");

-- CreateIndex
CREATE UNIQUE INDEX "SourceRecord_connectionId_providerObjectId_key" ON "SourceRecord"("connectionId", "providerObjectId");

-- CreateIndex
CREATE INDEX "IncomingEvent_connectionId_receivedAt_idx" ON "IncomingEvent"("connectionId", "receivedAt");

-- CreateIndex
CREATE UNIQUE INDEX "IncomingEvent_connectionId_providerEventId_key" ON "IncomingEvent"("connectionId", "providerEventId");

-- CreateIndex
CREATE INDEX "ProcessingJob_state_nextRunAt_idx" ON "ProcessingJob"("state", "nextRunAt");

-- CreateIndex
CREATE INDEX "ProcessingJob_leaseExpiresAt_idx" ON "ProcessingJob"("leaseExpiresAt");

-- CreateIndex
CREATE INDEX "ProcessingJob_sourceId_contentHash_pipelineVersion_idx" ON "ProcessingJob"("sourceId", "contentHash", "pipelineVersion");

-- CreateIndex
CREATE INDEX "Candidate_userId_reviewState_idx" ON "Candidate"("userId", "reviewState");

-- CreateIndex
CREATE INDEX "Candidate_sourceId_idx" ON "Candidate"("sourceId");

-- CreateIndex
CREATE UNIQUE INDEX "Candidate_userId_legacyExternalId_key" ON "Candidate"("userId", "legacyExternalId");

-- CreateIndex
CREATE INDEX "TaskSourceLink_userId_idx" ON "TaskSourceLink"("userId");

-- CreateIndex
CREATE INDEX "TaskSourceLink_sourceId_idx" ON "TaskSourceLink"("sourceId");

-- CreateIndex
CREATE UNIQUE INDEX "TaskSourceLink_taskId_sourceId_key" ON "TaskSourceLink"("taskId", "sourceId");

-- CreateIndex
CREATE INDEX "PublicationAudit_candidateId_createdAt_idx" ON "PublicationAudit"("candidateId", "createdAt");

-- CreateIndex
CREATE INDEX "PublicationAudit_userId_createdAt_idx" ON "PublicationAudit"("userId", "createdAt");

-- CreateIndex
CREATE INDEX "IntegrationNotice_userId_seenAt_idx" ON "IntegrationNotice"("userId", "seenAt");

-- CreateIndex
CREATE UNIQUE INDEX "IntegrationNotice_userId_dedupeKey_key" ON "IntegrationNotice"("userId", "dedupeKey");

-- CreateIndex
CREATE INDEX "LedgerImport_userId_createdAt_idx" ON "LedgerImport"("userId", "createdAt");

-- AddForeignKey
ALTER TABLE "Organization" ADD CONSTRAINT "Organization_ownerId_fkey" FOREIGN KEY ("ownerId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "Membership" ADD CONSTRAINT "Membership_organizationId_fkey" FOREIGN KEY ("organizationId") REFERENCES "Organization"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "Membership" ADD CONSTRAINT "Membership_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "IntegrationConnection" ADD CONSTRAINT "IntegrationConnection_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "IntegrationConnection" ADD CONSTRAINT "IntegrationConnection_organizationId_fkey" FOREIGN KEY ("organizationId") REFERENCES "Organization"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "SourcePolicy" ADD CONSTRAINT "SourcePolicy_connectionId_fkey" FOREIGN KEY ("connectionId") REFERENCES "IntegrationConnection"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "SourcePolicy" ADD CONSTRAINT "SourcePolicy_organizationId_fkey" FOREIGN KEY ("organizationId") REFERENCES "Organization"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "IdentityMapping" ADD CONSTRAINT "IdentityMapping_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "SourceRecord" ADD CONSTRAINT "SourceRecord_connectionId_fkey" FOREIGN KEY ("connectionId") REFERENCES "IntegrationConnection"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "IncomingEvent" ADD CONSTRAINT "IncomingEvent_connectionId_fkey" FOREIGN KEY ("connectionId") REFERENCES "IntegrationConnection"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "IncomingEvent" ADD CONSTRAINT "IncomingEvent_sourceId_fkey" FOREIGN KEY ("sourceId") REFERENCES "SourceRecord"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ProcessingJob" ADD CONSTRAINT "ProcessingJob_connectionId_fkey" FOREIGN KEY ("connectionId") REFERENCES "IntegrationConnection"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ProcessingJob" ADD CONSTRAINT "ProcessingJob_sourceId_fkey" FOREIGN KEY ("sourceId") REFERENCES "SourceRecord"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "Candidate" ADD CONSTRAINT "Candidate_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "Candidate" ADD CONSTRAINT "Candidate_sourceId_fkey" FOREIGN KEY ("sourceId") REFERENCES "SourceRecord"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "Candidate" ADD CONSTRAINT "Candidate_jobId_fkey" FOREIGN KEY ("jobId") REFERENCES "ProcessingJob"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TaskSourceLink" ADD CONSTRAINT "TaskSourceLink_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TaskSourceLink" ADD CONSTRAINT "TaskSourceLink_taskId_fkey" FOREIGN KEY ("taskId") REFERENCES "Task"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TaskSourceLink" ADD CONSTRAINT "TaskSourceLink_sourceId_fkey" FOREIGN KEY ("sourceId") REFERENCES "SourceRecord"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TaskSourceLink" ADD CONSTRAINT "TaskSourceLink_candidateId_fkey" FOREIGN KEY ("candidateId") REFERENCES "Candidate"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "PublicationAudit" ADD CONSTRAINT "PublicationAudit_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "PublicationAudit" ADD CONSTRAINT "PublicationAudit_candidateId_fkey" FOREIGN KEY ("candidateId") REFERENCES "Candidate"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "IntegrationNotice" ADD CONSTRAINT "IntegrationNotice_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "IntegrationNotice" ADD CONSTRAINT "IntegrationNotice_connectionId_fkey" FOREIGN KEY ("connectionId") REFERENCES "IntegrationConnection"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "LedgerImport" ADD CONSTRAINT "LedgerImport_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

