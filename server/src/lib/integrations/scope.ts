export interface ExclusionRule {
  /** Case-insensitive substring match against the provider title. Empty rules list means no exclusions. */
  titleContains?: string[];
}

export function isExcludedByMetadata(
  title: string | null | undefined,
  rules: ExclusionRule | null | undefined
): boolean {
  const needles = rules?.titleContains ?? [];
  if (!title || needles.length === 0) return false;
  const lower = title.toLowerCase();
  return needles.some((n) => n.trim() && lower.includes(n.trim().toLowerCase()));
}

export function isExcludedByContent(
  text: string,
  rules: ExclusionRule | null | undefined
): boolean {
  const needles = rules?.titleContains ?? [];
  if (!text || needles.length === 0) return false;
  const lower = text.toLowerCase();
  return needles.some((n) => n.trim() && lower.includes(n.trim().toLowerCase()));
}
