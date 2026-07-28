"use client";
import { useEffect, useState, useCallback } from "react";
import { supabase } from "@/lib/supabase";
import type { AdminStats, Profile, AuditLog, Certificate } from "@/lib/types";
import { writeAuditLog } from "@/lib/audit";

export function useAdminStats() {
  const [stats, setStats] = useState<AdminStats>({
    total_students: 0, total_registrations: 0, total_attendance: 0,
    total_events: 0, total_clubs: 0, total_certificates: 0,
  });
  const [loading, setLoading] = useState(true);

  const fetch = useCallback(async () => {
    // Single RPC call instead of 6 separate round-trips
    const [students, registrations, attendance, events, clubs, certs] = await Promise.all([
      supabase.from("profiles").select("*", { count: "exact", head: true }).eq("role", "student"),
      supabase.from("registrations").select("*", { count: "exact", head: true }),
      supabase.from("attendance").select("*", { count: "exact", head: true }),
      supabase.from("events").select("*", { count: "exact", head: true }),
      supabase.from("clubs").select("*", { count: "exact", head: true }),
      supabase.from("certificates").select("*", { count: "exact", head: true }),
    ]);
    setStats({
      total_students: students.count || 0,
      total_registrations: registrations.count || 0,
      total_attendance: attendance.count || 0,
      total_events: events.count || 0,
      total_clubs: clubs.count || 0,
      total_certificates: certs.count || 0,
    });
    setLoading(false);
  }, []);

  useEffect(() => { fetch(); }, [fetch]);
  return { stats, loading, refetch: fetch };
}

// ── Paginated user list (fixes ADM-02: no more 500KB payload) ───────────────
const PAGE_SIZE = 50;

export function useAllUsers() {
  const [users, setUsers] = useState<Profile[]>([]);
  const [loading, setLoading] = useState(true);
  const [page, setPage] = useState(0);
  const [hasMore, setHasMore] = useState(true);

  const fetchPage = useCallback(async (pageIndex: number) => {
    setLoading(true);
    const from = pageIndex * PAGE_SIZE;
    const to = from + PAGE_SIZE - 1;
    const { data, error } = await supabase
      .from("profiles")
      .select("id, name, email, registration_no, role, department, year, avatar_url, xp, level, is_banned, created_at, updated_at, bio")
      .order("created_at", { ascending: false })
      .range(from, to);

    if (!error && data) {
      setUsers(prev => pageIndex === 0 ? data : [...prev, ...data]);
      setHasMore(data.length === PAGE_SIZE);
    }
    setLoading(false);
  }, []);

  useEffect(() => { fetchPage(0); }, [fetchPage]);

  const loadMore = () => {
    if (!loading && hasMore) {
      const next = page + 1;
      setPage(next);
      fetchPage(next);
    }
  };

  const updateRole = async (userId: string, role: "student" | "admin" | "club_admin") => {
    const { error } = await supabase.rpc("admin_set_role", { target_id: userId, new_role: role });
    if (error) throw error;
    // audit_log written by DB function — no double write needed here
    setUsers(prev => prev.map(u => u.id === userId ? { ...u, role } : u));
  };

  const toggleBan = async (userId: string, isBanned: boolean) => {
    const { error } = await supabase.rpc("admin_set_ban", { target_id: userId, banned: !isBanned });
    if (error) throw error;
    // audit_log written by DB function
    setUsers(prev => prev.map(u => u.id === userId ? { ...u, is_banned: !isBanned } : u));
  };

  return { users, loading, hasMore, loadMore, updateRole, toggleBan };
}

export function useAuditLogs() {
  const [logs, setLogs] = useState<AuditLog[]>([]);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    const fetch = async () => {
      const { data } = await supabase
        .from("audit_logs")
        .select("*")
        .order("created_at", { ascending: false })
        .limit(100);
      setLogs(data || []);
      setLoading(false);
    };
    fetch();

    const channel = (supabase.channel("audit-live") as any)
      .on("postgres_changes", { event: "INSERT", schema: "public", table: "audit_logs" },
        (payload: any) => setLogs(prev => [payload.new, ...prev]))
      .subscribe();
    return () => { supabase.removeChannel(channel).catch(() => {}); };
  }, []);

  return { logs, loading };
}

// ── Certificate issuance with attendance prerequisite check (P1-7) ───────────
export async function issueCertificate(userId: string, eventId: string, title: string, fileUrl = "") {
  // Prerequisite: verify student actually attended
  const { data: attended } = await supabase
    .from("attendance")
    .select("id")
    .eq("user_id", userId)
    .eq("event_id", eventId)
    .maybeSingle();

  if (!attended) {
    throw new Error("Cannot issue certificate: student has no attendance record for this event.");
  }

  const { data, error } = await supabase
    .from("certificates")
    .insert({ user_id: userId, event_id: eventId, title, file_url: fileUrl })
    .select()
    .single();
  if (error) throw error;

  await supabase.from("notifications").insert({
    user_id: userId,
    title: "Certificate Issued! 🏅",
    body: `Your certificate for "${title}" is ready to download.`,
    type: "success",
    link: "/certificates",
  });

  // Audit log is written by the on_certificate_insert_log DB trigger — no client-side write needed.

  return data;
}

export async function issueCertificateWithFile(
  userId: string,
  eventId: string,
  title: string,
  file?: File
) {
  // Prerequisite: verify student actually attended
  const { data: attended } = await supabase
    .from("attendance")
    .select("id")
    .eq("user_id", userId)
    .eq("event_id", eventId)
    .maybeSingle();

  if (!attended) {
    throw new Error("Cannot issue certificate: student has no attendance record for this event.");
  }

  const { data: cert, error } = await supabase
    .from("certificates")
    .insert({ user_id: userId, event_id: eventId, title })
    .select()
    .single();
  if (error) throw error;

  let fileUrl = "";
  if (file) {
    const { uploadCertificatePdf } = await import("@/lib/storage");
    fileUrl = await uploadCertificatePdf(userId, cert.id, file);
    await supabase.from("certificates").update({ file_url: fileUrl }).eq("id", cert.id);
  }

  await supabase.from("notifications").insert({
    user_id: userId,
    title: "Certificate Issued! 🏅",
    body: `Your certificate for "${title}" is ready.`,
    type: "success",
    link: "/certificates",
  });

  // Audit log is written by the on_certificate_insert_log DB trigger — no client-side write needed.

  return { ...cert, file_url: fileUrl };
}

export async function sendAnnouncement(title: string, body: string, authorId: string, isGlobal = true, clubId?: string) {
  const { error } = await supabase.from("announcements").insert({
    title,
    body,
    author_id: authorId,
    is_global: isGlobal,
    club_id: clubId ?? null,
  });
  if (error) throw error;

  await writeAuditLog(authorId, "ANNOUNCEMENT_SENT", authorId, title, body.slice(0, 100));
}

// ── Certificates with proper typing ─────────────────────────────────────────
export function useCertificates(userId?: string) {
  const [certificates, setCertificates] = useState<Certificate[]>([]);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    const fetch = async () => {
      let uid = userId;
      if (!uid) {
        const { data: { user } } = await supabase.auth.getUser();
        uid = user?.id;
      }
      if (!uid) { setLoading(false); return; }
      const { data } = await supabase
        .from("certificates")
        .select("*, event:events(title, category, event_date)")
        .eq("user_id", uid)
        .order("issued_at", { ascending: false });
      setCertificates((data as Certificate[]) || []);
      setLoading(false);
    };
    fetch();
  }, [userId]);

  return { certificates, loading };
}
