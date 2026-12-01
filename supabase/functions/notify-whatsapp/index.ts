import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), {
      status,
      headers: { ...cors, "Content-Type": "application/json" },
    });

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) return json({ success: false, error: "Unauthorized" }, 401);
    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
      auth: { persistSession: false },
    });
    const { data: authData, error: authError } = await userClient.auth.getUser();
    if (authError || !authData.user) return json({ success: false, error: "Invalid session" }, 401);

    const { report_id } = await req.json();
    if (!report_id) return json({ success: false, error: "report_id is required" }, 400);
    const admin = createClient(supabaseUrl, serviceKey, { auth: { persistSession: false } });
    const { data: report, error: reportError } = await admin
      .from("tmr_incident_reports").select("*").eq("id", report_id).single();
    if (reportError || !report) return json({ success: false, error: "Report not found" }, 404);

    const { data: callerProfile } = await admin
      .from("tmr_guard_profiles").select("role").eq("id", authData.user.id).single();
    if (report.guard_id !== authData.user.id && callerProfile?.role !== "admin") {
      return json({ success: false, error: "Forbidden" }, 403);
    }

    const token = Deno.env.get("WHATSAPP_TOKEN");
    const phoneNumberId = Deno.env.get("WHATSAPP_PHONE_NUMBER_ID");
    const recipient = Deno.env.get("WHATSAPP_ADMIN_TO") || "6285155376532";
    const version = Deno.env.get("WHATSAPP_API_VERSION") || "v23.0";
    const templateName = Deno.env.get("WHATSAPP_TEMPLATE_NAME") || "tmr_security_incident";
    const language = Deno.env.get("WHATSAPP_TEMPLATE_LANGUAGE") || "id";
    if (!token || !phoneNumberId) {
      return json({ success: false, configured: false, error: "WhatsApp Cloud API secrets are not configured" });
    }
    if (!report.photo_path) return json({ success: false, error: "Incident photo is required" }, 400);

    const { data: guard } = await admin
      .from("tmr_guard_profiles").select("full_name,nip").eq("id", report.guard_id).single();
    const { data: signed, error: signedError } = await admin.storage
      .from("tmr-private").createSignedUrl(report.photo_path, 3600);
    if (signedError || !signed?.signedUrl) throw new Error("Could not create a temporary evidence-photo URL");

    // Create this approved Meta template with an IMAGE header and four body variables:
    // {{1}} guard, {{2}} category, {{3}} incident location, {{4}} incident description.
    const payload = {
      messaging_product: "whatsapp",
      to: recipient,
      type: "template",
      template: {
        name: templateName,
        language: { code: language },
        components: [
          { type: "header", parameters: [{ type: "image", image: { link: signed.signedUrl } }] },
          {
            type: "body",
            parameters: [
              { type: "text", text: guard?.full_name || "Petugas" },
              { type: "text", text: report.category },
              { type: "text", text: report.location_text },
              { type: "text", text: report.description.slice(0, 900) },
            ],
          },
        ],
      },
    };
    const response = await fetch(`https://graph.facebook.com/${version}/${phoneNumberId}/messages`, {
      method: "POST",
      headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
      body: JSON.stringify(payload),
    });
    const result = await response.json();
    if (!response.ok) throw new Error(result?.error?.message || "WhatsApp API request failed");
    return json({ success: true, image_sent: true, message_id: result?.messages?.[0]?.id });
  } catch (error) {
    return json({ success: false, error: error instanceof Error ? error.message : "Unexpected error" }, 500);
  }
});
