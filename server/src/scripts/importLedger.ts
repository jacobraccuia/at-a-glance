import "dotenv/config";
import { prisma } from "../db/client.js";
import { importLedger } from "../lib/integrations/importLedger.js";

async function main() {
  const args = process.argv.slice(2);
  const email = argValue(args, "--email");
  const ledgerPath = argValue(args, "--ledger");
  const ackPath = argValue(args, "--ack");
  const dryRun = args.includes("--dry-run");
  const backupDir = argValue(args, "--backup-dir") ?? undefined;

  if (!email || !ledgerPath || !ackPath) {
    console.error("usage: npm run import-ledger -- --email <email> --ledger <path> --ack <path> [--dry-run] [--backup-dir <path>]");
    process.exit(1);
  }

  const user = await prisma.user.findUnique({ where: { email } });
  if (!user) {
    console.error(`No Taskr account for ${email}`);
    process.exit(1);
  }

  const report = await importLedger({
    userId: user.id,
    ledgerPath,
    ackPath,
    dryRun,
    backupDir,
  });
  console.log(JSON.stringify(report, null, 2));
}

function argValue(args: string[], name: string): string | null {
  const index = args.indexOf(name);
  if (index < 0) return null;
  return args[index + 1] ?? null;
}

main()
  .catch((error) => {
    console.error(error instanceof Error ? error.message : error);
    process.exit(1);
  })
  .finally(async () => {
    await prisma.$disconnect();
  });
