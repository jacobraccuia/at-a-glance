/**
 * Fields safe to send to the personal planning assistant, search, and notices.
 * Source evidence is never included here.
 */
export function assistantTaskContext(
  tasks: Array<{ id: string; title: string; status: string; waitingOn?: string | null; attentionDate?: Date | null; hardDeadline?: Date | null }>
) {
  return tasks.map((task) => ({
    id: task.id,
    title: task.title,
    status: task.status,
    waitingOn: task.waitingOn ?? null,
    attentionDate: task.attentionDate?.toISOString() ?? null,
    hardDeadline: task.hardDeadline?.toISOString() ?? null,
  }));
}

export function noticeSafeTitle(title: string): string {
  return title.slice(0, 200);
}

/** Redact obvious secrets and long bodies from log lines. */
export function safeLogDetail(detail: string, max = 300): string {
  return detail
    .replace(/sk-[A-Za-z0-9_-]+/g, "sk-redacted")
    .replace(/tr_wh_[A-Za-z0-9_-]+/g, "tr_wh_redacted")
    .replace(/krsp_u_[A-Za-z0-9]+/g, "krsp_u_redacted")
    .slice(0, max);
}
