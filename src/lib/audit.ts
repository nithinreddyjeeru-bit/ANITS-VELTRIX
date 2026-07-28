import { supabase } from "@/lib/supabase";

export type AuditActionType =
  | "ROLE_CHANGE"
  | "USER_BANNED"
  | "USER_UNBANNED"
  | "XP_AWARDED"
  | "CERTIFICATE_ISSUED"
  | "EVENT_CREATED"
  | "EVENT_DELETED"
  | "EVENT_UPDATED"
  | "CLUB_APPROVED"
  | "ANNOUNCEMENT_SENT";

/**
 * Write an entry to audit_logs.
 * Call this after any admin action. Silently swallows errors so it never
 * breaks the primary user flow.
 */
export async function writeAuditLog(
  adminId: string,
  action: AuditActionType,
  targetId: string,
  targetName: string,
  details: string
): Promise<void> {
  try {
    await supabase.from("audit_logs").insert({
      admin_id: adminId,
      action_type: action,
      target_id: targetId,
      target_name: targetName,
      details,
    });
  } catch {
    // Audit log failure must never break the primary operation.
    console.warn("[audit] Failed to write audit log:", action, targetId);
  }
}
