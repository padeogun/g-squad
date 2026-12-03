// -------------------------------------------------------------------------------------
// send-kyc-invite: Sends KYC (Know Your Church) session invitations via email and/or
// WhatsApp. Called by the TECi Coordinator or Operations Lead from /teci/invite.
//
// The browser creates the kyc_invitations rows first (via RPC), then POSTs their IDs
// here. This function fetches the full rows using the service role (bypassing RLS),
// dispatches messages, and updates sent_at / status on each row.
//
// Email:    Resend — same RESEND_API_KEY secret used by send-newsletter.
// WhatsApp: Twilio WhatsApp Business API.
//           Prerequisites before use:
//             1. Create a Twilio account at twilio.com
//             2. Enable the WhatsApp Business Sender (sandbox or approved number)
//             3. Create a message template named "kyc_invite" (body below) and get it
//                approved by Meta via the Twilio console
//             4. Add these secrets to the Supabase project:
//                  TWILIO_ACCOUNT_SID   — e.g. ACxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
//                  TWILIO_AUTH_TOKEN    — the auth token from your Twilio console
//                  TWILIO_WHATSAPP_FROM — your WhatsApp number, e.g. whatsapp:+447700123456
//             If these secrets are absent, the WhatsApp channel is skipped and the row
//             is marked 'partial' (email still sends).
//
// Optional secret: KYC_EMAIL_FROM — the From address for invitation emails.
//   Defaults to: G-Squad Team <no-reply@tecmanchester.org>
//   Must be a Resend-verified sender domain.
// -------------------------------------------------------------------------------------
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.47.10";

// CORS headers used for browser → Edge Function requests.
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });

  try {
    // --- Auth: only valid Supabase JWTs may call this function ---
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return new Response(JSON.stringify({ error: "Missing auth header" }), {
        status: 401,
        headers: { ...CORS, "Content-Type": "application/json" },
      });
    }

    // Service-role client for DB reads/writes (bypasses RLS).
    const admin = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
      { auth: { persistSession: false } }
    );

    // Caller-scoped client to verify role (uses the browser JWT).
    const caller = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_ANON_KEY")!,
      {
        auth: { persistSession: false },
        global: { headers: { Authorization: authHeader } },
      }
    );

    // Verify the caller has the right role.
    const { data: me, error: meErr } = await caller.rpc("get_my_roles");
    if (meErr || !me) {
      return jsonError("Could not verify caller roles", 403);
    }
    const roles: string[] = Array.isArray(me) ? me.map((r: { role: string }) => r.role) : [];
    if (!roles.includes("teci_coordinator") && !roles.includes("operations_lead")) {
      return jsonError("Insufficient permissions", 403);
    }

    const body = await req.json() as { invitation_ids: string[] };
    if (!Array.isArray(body.invitation_ids) || body.invitation_ids.length === 0) {
      return jsonError("invitation_ids must be a non-empty array", 400);
    }

    // Fetch the full invitation rows.
    const { data: invitations, error: fetchErr } = await admin
      .from("kyc_invitations")
      .select(`
        id, church_id, project_id, person_id, invitee_name,
        invitee_email, invitee_phone, channels,
        projects ( name, starts_at )
      `)
      .in("id", body.invitation_ids)
      .eq("status", "pending");

    if (fetchErr) return jsonError(fetchErr.message, 500);
    if (!invitations || invitations.length === 0) {
      return jsonError("No pending invitations found for those IDs", 404);
    }

    const results: Array<{ id: string; status: string; error?: string }> = [];

    for (const inv of invitations) {
      const project = inv.projects as { name: string; starts_at: string | null } | null;
      const eventDate = project?.starts_at
        ? new Date(project.starts_at).toLocaleDateString("en-GB", {
            weekday: "long", day: "numeric", month: "long", year: "numeric",
          })
        : "a date to be confirmed";
      const eventName = project?.name ?? "Know Your Church";

      const channels: string[] = inv.channels as string[];
      let emailOk = !channels.includes("email");
      let waOk    = !channels.includes("whatsapp");
      let errorParts: string[] = [];

      // --- Email via Resend ---
      if (channels.includes("email") && inv.invitee_email) {
        const resendKey = Deno.env.get("RESEND_API_KEY");
        const fromAddr  = Deno.env.get("KYC_EMAIL_FROM") ?? "G-Squad Team <no-reply@tecmanchester.org>";

        if (!resendKey) {
          errorParts.push("RESEND_API_KEY not configured");
        } else {
          const html = buildEmailHtml(inv.invitee_name, eventName, eventDate);
          const res = await fetch("https://api.resend.com/emails", {
            method: "POST",
            headers: {
              Authorization: `Bearer ${resendKey}`,
              "Content-Type": "application/json",
            },
            body: JSON.stringify({
              from:    fromAddr,
              to:      inv.invitee_email,
              subject: `You're invited: ${eventName}`,
              html,
            }),
          });
          if (!res.ok) {
            const txt = await res.text().catch(() => "unknown");
            errorParts.push(`Email failed: ${txt.slice(0, 200)}`);
          } else {
            emailOk = true;
          }
        }
      }

      // --- WhatsApp via Twilio ---
      if (channels.includes("whatsapp") && inv.invitee_phone) {
        const sid  = Deno.env.get("TWILIO_ACCOUNT_SID");
        const tok  = Deno.env.get("TWILIO_AUTH_TOKEN");
        const from = Deno.env.get("TWILIO_WHATSAPP_FROM");

        if (!sid || !tok || !from) {
          // Secrets not configured yet — mark as not attempted and document why.
          errorParts.push(
            "WhatsApp not configured: add TWILIO_ACCOUNT_SID, TWILIO_AUTH_TOKEN, " +
            "and TWILIO_WHATSAPP_FROM as Supabase secrets."
          );
        } else {
          // Twilio WhatsApp requires a pre-approved template for outbound messages.
          // Template name: kyc_invite  (approve this in your Twilio console)
          // Template body: "Hi {{1}}, you're invited to {{2}} on {{3}} at TEC Manchester.
          //                 Reply YES to confirm your place or NO to decline."
          const to = inv.invitee_phone.startsWith("whatsapp:")
            ? inv.invitee_phone
            : `whatsapp:${inv.invitee_phone}`;

          const params = new URLSearchParams({
            From:              from,
            To:                to,
            ContentSid:        "", // Set this to your Twilio content template SID
            // If not using Content Templates API, use Body instead:
            Body: `Hi ${inv.invitee_name}, you're invited to ${eventName} on ${eventDate} at TEC Manchester. Reply YES to confirm your place or NO to decline.`,
          });

          const twRes = await fetch(
            `https://api.twilio.com/2010-04-01/Accounts/${sid}/Messages.json`,
            {
              method: "POST",
              headers: {
                Authorization: `Basic ${btoa(`${sid}:${tok}`)}`,
                "Content-Type": "application/x-www-form-urlencoded",
              },
              body: params.toString(),
            }
          );

          if (!twRes.ok) {
            const txt = await twRes.text().catch(() => "unknown");
            errorParts.push(`WhatsApp failed: ${txt.slice(0, 200)}`);
          } else {
            waOk = true;
          }
        }
      }

      // Decide the final status for this invitation.
      const allOk     = emailOk && waOk;
      const noneOk    = !emailOk && !waOk;
      const finalStatus = allOk ? "sent" : noneOk ? "failed" : "partial";
      const errorStr  = errorParts.join(" | ").slice(0, 500) || null;

      await admin.from("kyc_invitations").update({
        status:       finalStatus,
        sent_at:      allOk || (!noneOk) ? new Date().toISOString() : null,
        error_detail: errorStr,
      }).eq("id", inv.id);

      results.push({ id: inv.id, status: finalStatus, error: errorStr ?? undefined });
    }

    return new Response(JSON.stringify({ results }), {
      status: 200,
      headers: { ...CORS, "Content-Type": "application/json" },
    });
  } catch (err) {
    const msg = err instanceof Error ? err.message : "unexpected error";
    return jsonError(msg, 500);
  }
});

// ----- Helpers ----------------------------------------------------------------

function jsonError(message: string, status: number): Response {
  return new Response(JSON.stringify({ error: message }), {
    status,
    headers: { ...CORS, "Content-Type": "application/json" },
  });
}

// Plain HTML invite email that follows the same styling approach as send-newsletter.
function buildEmailHtml(name: string, eventName: string, eventDate: string): string {
  const esc = (s: string) =>
    s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");

  return `<!DOCTYPE html>
<html lang="en">
<head><meta charset="utf-8"><title>${esc(eventName)}</title></head>
<body style="margin:0;padding:0;background:#f4f4f4;font-family:Arial,sans-serif;">
  <table width="100%" cellpadding="0" cellspacing="0" style="background:#f4f4f4;padding:32px 0;">
    <tr><td align="center">
      <table width="600" cellpadding="0" cellspacing="0" style="background:#ffffff;border-radius:8px;overflow:hidden;max-width:600px;">
        <tr><td style="background:#0a1f44;padding:24px 32px;">
          <p style="margin:0;color:#ffffff;font-size:20px;font-weight:bold;">TEC Manchester</p>
        </td></tr>
        <tr><td style="padding:32px;">
          <p style="margin:0 0 16px;font-size:18px;font-weight:bold;color:#0a1f44;">
            You're invited — ${esc(eventName)}
          </p>
          <p style="margin:0 0 16px;font-size:15px;color:#333333;">Hi ${esc(name)},</p>
          <p style="margin:0 0 16px;font-size:15px;color:#333333;">
            We'd love to invite you to <strong>${esc(eventName)}</strong> on
            <strong>${esc(eventDate)}</strong>.
          </p>
          <p style="margin:0 0 16px;font-size:15px;color:#333333;">
            Know Your Church is the first step in TEC's training programme (TECi).
            It's a chance to learn more about how TEC works, our values, and how you can
            be part of what God is doing here.
          </p>
          <p style="margin:0 0 16px;font-size:15px;color:#333333;">
            Please reply to this email to confirm your place, or speak to the TECi
            Coordinator for more details.
          </p>
          <p style="margin:32px 0 0;font-size:14px;color:#666666;">
            See you there!<br>The G-Squad Team at TEC Manchester
          </p>
        </td></tr>
        <tr><td style="background:#f4f4f4;padding:16px 32px;text-align:center;">
          <p style="margin:0;font-size:12px;color:#999999;">
            TEC Manchester · G-Squad Planner
          </p>
        </td></tr>
      </table>
    </td></tr>
  </table>
</body>
</html>`;
}
