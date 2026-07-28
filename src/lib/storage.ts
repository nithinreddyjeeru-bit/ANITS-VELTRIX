import { supabase } from "./supabase";

const CERT_BUCKET = "certificates";
const AVATAR_BUCKET = "avatars";
const BANNER_BUCKET = "banners";

const MB = 1024 * 1024;
const IMAGE_TYPES = ["image/jpeg", "image/png", "image/webp", "image/gif"];

function assertFile(file: File, { maxBytes, allowedTypes, label }: { maxBytes: number; allowedTypes: string[]; label: string }) {
  if (file.type && !allowedTypes.includes(file.type)) {
    throw new Error(`${label} must be one of: ${allowedTypes.map(t => t.split("/")[1]).join(", ")}`);
  }
  if (file.size > maxBytes) {
    throw new Error(`${label} is too large (max ${Math.round(maxBytes / MB)}MB)`);
  }
}

export async function uploadEventBanner(userId: string, file: File): Promise<string> {
  assertFile(file, { maxBytes: 5 * MB, allowedTypes: IMAGE_TYPES, label: "Event banner" });

  const ext = file.name.split(".").pop() || "jpg";
  const path = `${userId}/${Date.now()}.${ext}`;
  const { error } = await supabase.storage
    .from(BANNER_BUCKET)
    .upload(path, file, { upsert: true, contentType: file.type || "image/jpeg" });

  if (error) throw error;

  const { data } = supabase.storage.from(BANNER_BUCKET).getPublicUrl(path);
  return data.publicUrl;
}

export async function uploadCertificatePdf(
  userId: string,
  certificateId: string,
  file: File
): Promise<string> {
  assertFile(file, { maxBytes: 10 * MB, allowedTypes: ["application/pdf"], label: "Certificate file" });

  const path = `${userId}/${certificateId}.pdf`;
  const { error } = await supabase.storage
    .from(CERT_BUCKET)
    .upload(path, file, { upsert: true, contentType: "application/pdf" });

  if (error) throw error;

  const { data } = supabase.storage.from(CERT_BUCKET).getPublicUrl(path);
  return data.publicUrl;
}

export async function uploadAvatar(userId: string, file: File): Promise<string> {
  assertFile(file, { maxBytes: 2 * MB, allowedTypes: IMAGE_TYPES, label: "Avatar image" });

  const ext = file.name.split(".").pop() || "jpg";
  const path = `${userId}/avatar.${ext}`;
  const { error } = await supabase.storage
    .from(AVATAR_BUCKET)
    .upload(path, file, { upsert: true });

  if (error) throw error;

  const { data } = supabase.storage.from(AVATAR_BUCKET).getPublicUrl(path);
  return data.publicUrl;
}
