import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { SignJWT, importPKCS8 } from "https://deno.land/x/jose@v5.2.0/index.ts";

const rawServiceAccount = Deno.env.get("FIREBASE_SERVICE_ACCOUNT") ?? "";
const supabase = createClient(
  Deno.env.get("SUPABASE_URL") ?? "",
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""
);

interface StaffRow {
  fcm_token: string | null;
  role: string | null;
}

interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
}

function parseServiceAccount(): ServiceAccount {
  if (!rawServiceAccount.trim()) {
    throw new Error("El secreto FIREBASE_SERVICE_ACCOUNT está vacío en Supabase.");
  }
  const parsed = JSON.parse(rawServiceAccount);
  if (!parsed?.private_key || !parsed?.client_email || !parsed?.project_id) {
    throw new Error("FIREBASE_SERVICE_ACCOUNT no contiene project_id, client_email o private_key.");
  }
  return parsed as ServiceAccount;
}

async function getFirebaseAccessToken(serviceAccount: ServiceAccount): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const cleanPrivateKey = String(serviceAccount.private_key).replace(/\\n/g, "\n");
  const privateKey = await importPKCS8(cleanPrivateKey, "RS256");

  const jwt = await new SignJWT({
    scope: "https://www.googleapis.com/auth/firebase.messaging",
  })
    .setProtectedHeader({ alg: "RS256", typ: "JWT" })
    .setIssuer(serviceAccount.client_email)
    .setSubject(serviceAccount.client_email)
    .setAudience("https://oauth2.googleapis.com/token")
    .setIssuedAt(now)
    .setExpirationTime(now + 3600)
    .sign(privateKey);

  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: jwt,
    }),
  });

  const data = await res.json();
  if (!data.access_token) {
    throw new Error(`Error al obtener token OAuth de Firebase: ${JSON.stringify(data)}`);
  }
  return data.access_token;
}

async function sendFcm(
  projectId: string,
  accessToken: string,
  token: string,
  title: string,
  body: string,
  dataPayload: Record<string, string>
) {
  if (!token) return;
  const response = await fetch(
    `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`,
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${accessToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        message: {
          token,
          notification: { title, body },
          data: dataPayload,
          android: {
            priority: "HIGH",
            notification: {
              channel_id: "kotemal_high_priority_alerts",
              sound: "default",
              default_vibrate_timings: true,
              notification_priority: "PRIORITY_MAX",
              visibility: "PUBLIC",
            },
          },
        },
      }),
    }
  );

  if (!response.ok) {
    const errText = await response.text();
    console.error(`Error FCM enviando a token: ${errText}`);
  }
}

Deno.serve(async (req: Request) => {
  try {
    const payload = await req.json();
    const { table, type, record, old_record } = payload;
    const tokensToNotify: {
      token: string;
      title: string;
      body: string;
      data: Record<string, string>;
    }[] = [];

    if (table === "orders" && record) {
      const status = (record.status ?? "").toString().trim().toLowerCase();
      const oldStatus = (old_record?.status ?? "").toString().trim().toLowerCase();
      const deliveryType = (record.delivery_type ?? "").toString().trim().toLowerCase();
      const orderId = String(record.id ?? "");

      if (type === "INSERT" && status === "pendiente") {
        const { data: staff } = await supabase
          .from("profiles")
          .select("fcm_token, role")
          .in("role", ["admin", "cocina", "cocinero", "repartidor"])
          .not("fcm_token", "is", null);

        for (const u of (staff as StaffRow[] | null) ?? []) {
          if (!u.fcm_token) continue;
          const role = (u.role ?? "").toString().trim().toLowerCase();
          if (role === "repartidor" && deliveryType !== "domicilio") continue;
          const isDriver = role === "repartidor";
          tokensToNotify.push({
            token: u.fcm_token,
            title: isDriver ? `🛵 Nuevo domicilio #${orderId}` : `🍳 Nuevo pedido #${orderId}`,
            body: isDriver
              ? "Hay un nuevo pedido a domicilio disponible."
              : `Orden #${orderId} (${deliveryType || "local"}) recibida en cocina.`,
            data: { type: "order_new", order_id: orderId, role_target: role },
          });
        }
      }

      if (type === "UPDATE" && status !== oldStatus) {
        if (status === "listo" && deliveryType === "domicilio") {
          const assignedDriverId =
            record.delivery_driver_id ?? record.driver_id ?? record.repartidor_id;
          let query = supabase
            .from("profiles")
            .select("fcm_token")
            .eq("role", "repartidor")
            .not("fcm_token", "is", null);

          if (assignedDriverId) {
            query = query.eq("id", assignedDriverId);
          }
          const { data: drivers } = await query;
          for (const d of (drivers as { fcm_token: string | null }[] | null) ?? []) {
            if (!d.fcm_token) continue;
            tokensToNotify.push({
              token: d.fcm_token,
              title: `✅ Domicilio #${orderId} LISTO`,
              body: "El pedido ya salió de cocina y está listo para entrega.",
              data: { type: "order_ready", order_id: orderId },
            });
          }
        }

        let customerToken = String(record.customer_fcm_token ?? "");
        if (!customerToken && record.customer_id) {
          const { data: cust } = await supabase
            .from("profiles")
            .select("fcm_token")
            .eq("id", record.customer_id)
            .maybeSingle();
          customerToken = String(cust?.fcm_token ?? "");
        }

        const customerMessages: Record<string, { title: string; body: string }> = {
          "en cocina": {
            title: "🍳 Tu pedido está en cocina",
            body: "Ya estamos preparando tus platillos en K'OTEMAL.",
          },
          "listo": {
            title: "✅ ¡Tu pedido está listo!",
            body:
              deliveryType === "para_llevar"
                ? "Ya puedes pasar a recoger tu pedido en mostrador."
                : "Tu pedido está listo.",
          },
          "en camino": {
            title: "🛵 ¡Tu pedido va en camino!",
            body: "El repartidor va rumbo a tu ubicación.",
          },
          "entregado": {
            title: "🎉 Pedido entregado",
            body: "¡Buen provecho! Gracias por pedir en K'OTEMAL.",
          },
        };

        if (customerToken && customerMessages[status]) {
          tokensToNotify.push({
            token: customerToken,
            title: customerMessages[status].title,
            body: customerMessages[status].body,
            data: { type: "customer_order", order_id: orderId, status },
          });
        }
      }
    }

    if (
      table === "announcements" &&
      record?.is_active === true &&
      record?.send_push_on_open === true
    ) {
      if (type === "INSERT" || (type === "UPDATE" && old_record?.is_active !== true)) {
        const { data: allUsers } = await supabase
          .from("profiles")
          .select("fcm_token")
          .not("fcm_token", "is", null);

        const uniqueTokens = [
          ...new Set(
            ((allUsers as { fcm_token: string | null }[] | null) ?? [])
              .map((u) => u.fcm_token)
              .filter((t): t is string => Boolean(t))
          ),
        ];
        for (const token of uniqueTokens) {
          tokensToNotify.push({
            token,
            title: record.title ?? "📣 Comunicado K'OTEMAL",
            body: record.message ?? "",
            data: { type: "announcement", id: String(record.id ?? "") },
          });
        }
      }
    }

    if (tokensToNotify.length > 0) {
      const serviceAccount = parseServiceAccount();
      const accessToken = await getFirebaseAccessToken(serviceAccount);
      await Promise.all(
        tokensToNotify.map((item) =>
          sendFcm(serviceAccount.project_id, accessToken, item.token, item.title, item.body, {
            ...item.data,
            body: item.body,
          })
        )
      );
    }

    return new Response(JSON.stringify({ sent: tokensToNotify.length }), {
      headers: { "Content-Type": "application/json" },
    });
  } catch (err) {
    console.error("Error en send-push-notification:", err);
    return new Response(JSON.stringify({ error: String(err) }), {
      status: 500,
      headers: { "Content-Type": "application/json" },
    });
  }
});