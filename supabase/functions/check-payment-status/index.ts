import {serve} from "https://deno.land/std@0.224.0/http/server.ts";
import {createClient} from "https://esm.sh/@supabase/supabase-js@2";
import {getCorsHeaders} from "../_shared/cors.ts";

function jsonResponse(req: Request, data: unknown, status = 200) {
    return new Response(JSON.stringify(data), {
        status,
        headers: {
            ...getCorsHeaders(req),
            "Content-Type": "application/json",
        },
    });
}

const MIDTRANS_SERVER_KEY = Deno.env.get("MIDTRANS_SERVER_KEY");
const MIDTRANS_IS_PRODUCTION = Deno.env.get("MIDTRANS_IS_PRODUCTION") === "true";
const MIDTRANS_BASE_URL = MIDTRANS_IS_PRODUCTION
    ? "https://api.midtrans.com/v2"
    : "https://api.sandbox.midtrans.com/v2";

serve(async (req) => {
    const reply = (data: unknown, status = 200) => jsonResponse(req, data, status);

    if (req.method === "OPTIONS") {
        return new Response("ok", { headers: getCorsHeaders(req) });
    }

    try {
        /**
         * Only allow POST
         */
        if (req.method !== "POST") {
            return reply({error: "Method not allowed"}, 405);
        }

        if (!MIDTRANS_SERVER_KEY || !MIDTRANS_SERVER_KEY.trim()) {
            return reply({error: "Midtrans configuration is missing"}, 500);
        }

        /**
         * Authenticated Supabase client
         */
        const supabase = createClient(
            Deno.env.get("SUPABASE_URL")!,
            Deno.env.get("SUPABASE_ANON_KEY")!,
            {
                global: {
                    headers: {
                        Authorization: req.headers.get("Authorization") ?? ""
                    }
                }
            },
        );

        /**
         * Validate authenticated user
         */
        const {data: {user}, error: authError} = await supabase.auth.getUser();

        if (authError || !user) {
            return reply({error: "Unauthorized"}, 401);
        }

        /**
         * Parse request body
         */
        const body = await req.json();
        const orderId = body.order_id;
        const donationId = body.donation_id;

        if (!orderId && !donationId) {
            return reply({error: "order_id or donation_id is required"}, 400);
        }

        /**
         * Donation Payment Status Sync Mode (idempotent backup for webhook)
         */
        if (donationId) {
            const supabaseAdmin = createClient(
                Deno.env.get("SUPABASE_URL")!,
                Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
            );

            const {data: donation, error: donationError} = await supabaseAdmin
                .from("donations")
                .select("*, stores(name), store_contents(title)")
                .eq("id", donationId)
                .maybeSingle();

            if (donationError || !donation) {
                if (donationError) {
                    console.error("Donation lookup error:", donationError);
                }
                return reply({error: "Donation not found"}, 404);
            }

            if (donation.user_id !== user.id) {
                return reply({error: "Forbidden"}, 403);
            }

            if (
                donation.status === "distributed" ||
                donation.status === "paid" ||
                !donation.donation_number
            ) {
                return reply({
                    success: true,
                    payment_status: donation.status,
                    donation_status: donation.status,
                    midtrans_status: donation.status,
                    donation,
                });
            }

            const midtransResponse = await fetch(
                `${MIDTRANS_BASE_URL}/${donation.donation_number}/status`,
                {
                    method: "GET",
                    headers: {
                        Authorization: `Basic ${btoa(`${MIDTRANS_SERVER_KEY}:`)}`,
                        "Content-Type": "application/json",
                    },
                    signal: AbortSignal.timeout(10000),
                },
            );

            const midtransData = (await midtransResponse.json().catch(() => ({}))) as Record<string, unknown>;
            if (!midtransResponse.ok) {
                console.error("Midtrans donation status non-OK:", midtransResponse.status, midtransData);
            }
            if (midtransResponse.ok && String(midtransData.currency ?? "IDR").toUpperCase() !== "IDR") {
                console.error("Midtrans donation unsupported currency:", midtransData);
                return reply({error: "Unsupported currency"}, 400);
            }
            const txStatus = String(midtransData.transaction_status ?? "");
            const midtransOrderId = String(midtransData.order_id ?? "");
            const grossAmount = Number(midtransData.gross_amount ?? NaN);
            const expectedAmount = Math.round(Number(donation.amount ?? 0));
            const amountMatches =
                Number.isFinite(grossAmount) &&
                Math.round(grossAmount) === expectedAmount &&
                midtransOrderId === String(donation.donation_number);

            if (!midtransResponse.ok || !amountMatches) {
                return reply({
                    success: true,
                    payment_status: donation.status,
                    donation_status: donation.status,
                    midtrans_status: midtransData.transaction_status ?? donation.status,
                    donation,
                });
            }

            let newStatus = String(donation.status ?? "pending");
            if (
                txStatus === "settlement" ||
                (txStatus === "capture" && midtransData.fraud_status === "accept")
            ) {
                newStatus = "paid";
            } else if (txStatus === "expire") {
                newStatus = "expired";
            } else if (txStatus === "cancel" || txStatus === "deny") {
                newStatus = "failed";
            }

            let latestDonation = donation;
            if (
                donation.status !== "distributed" &&
                newStatus !== "pending" &&
                donation.status !== newStatus
            ) {
                const {data: updatedDonation, error: updateErr} = await supabaseAdmin
                    .from("donations")
                    .update({
                        status: newStatus,
                        paid_at: newStatus === "paid"
                            ? (donation.paid_at ?? new Date().toISOString())
                            : donation.paid_at,
                        payment_raw_response: midtransData,
                        updated_at: new Date().toISOString(),
                    })
                    .eq("id", donation.id)
                    .in("status", ["pending", "expired", "failed"])
                    .select("*, stores(name), store_contents(title)")
                    .maybeSingle();

                if (updateErr) {
                    console.error("Donation status update error:", updateErr);
                } else if (updatedDonation) {
                    latestDonation = updatedDonation;
                }
            }

            return reply({
                success: true,
                payment_status: latestDonation.status,
                donation_status: latestDonation.status,
                midtrans_status: midtransData.transaction_status ?? latestDonation.status,
                fraud_status: midtransData.fraud_status ?? null,
                donation: latestDonation,
            });
        }

        /**
         * Order Payment Status Mode (Active Reconciliation fallback for webhook)
         */
        const supabaseAdmin = createClient(
            Deno.env.get("SUPABASE_URL")!,
            Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
        );

        const {data: order, error: orderError} = await supabase
            .from("orders")
            .select(`
                id,
                user_id,
                order_number,
                status,
                payment_status,
                payment:payments (
                    id,
                    provider_transaction_id,
                    status,
                    amount
                )
            `)
            .eq("id", orderId)
            .single();

        if (orderError || !order) {
            if (orderError) {
                console.error("Order lookup error:", orderError);
            }
            return reply({error: "Order not found"}, 404);
        }

        /**
         * Validate order ownership
         */
        if (order.user_id !== user.id) {
            return reply({error: "Forbidden"}, 403);
        }

        /**
         * Fetch Midtrans transaction status
         */
        const midtransResponse = await fetch(
            `${MIDTRANS_BASE_URL}/${order.order_number}/status`,
            {
                method: "GET",
                headers: {
                    Authorization: `Basic ${btoa(`${MIDTRANS_SERVER_KEY}:`)}`,
                    "Content-Type": "application/json",
                },
                signal: AbortSignal.timeout(10000),
            },
        );

        const midtransData = (await midtransResponse.json().catch(() => ({}))) as Record<string, unknown>;
        if (!midtransResponse.ok) {
            console.error("Midtrans order status non-OK:", midtransResponse.status, midtransData);
        }
        const txStatus = String(midtransData.transaction_status ?? "");
        const fraudStatus = midtransData.fraud_status ? String(midtransData.fraud_status) : null;

        if (midtransResponse.ok) {
            if (String(midtransData.currency ?? "IDR").toUpperCase() !== "IDR") {
                console.error("Midtrans order unsupported currency:", midtransData);
                return reply({error: "Unsupported currency"}, 400);
            }

            const hasOrderId = midtransData.order_id !== undefined && midtransData.order_id !== null;
            const isSettleableTx = ["settlement", "capture", "expire", "cancel", "deny"].includes(txStatus);
            if ((hasOrderId || isSettleableTx) && String(midtransData.order_id ?? "") !== String(order.order_number)) {
                console.error("Midtrans order ID mismatch:", {
                    expectedOrderNumber: order.order_number,
                    midtransData,
                });
                return reply({error: "Order ID mismatch"}, 400);
            }
        }

        let paymentStatus = String(order.payment_status ?? "pending");
        let orderStatus = String(order.status ?? "pending");

        if (
            midtransResponse.ok &&
            ["settlement", "capture", "expire", "cancel", "deny"].includes(txStatus)
        ) {
            const {data: settlementResult, error: settlementError} = await supabaseAdmin.rpc(
                "process_order_payment_webhook",
                {
                    p_order_number: order.order_number,
                    p_transaction_status: txStatus,
                    p_fraud_status: fraudStatus,
                    p_gross_amount: Number(midtransData.gross_amount ?? 0),
                    p_raw_response: midtransData,
                },
            );

            if (settlementError) {
                console.error("Order settlement RPC error:", settlementError);
                return reply({
                    error: "Failed to process payment status",
                    payment_status: paymentStatus,
                    order_status: orderStatus,
                }, 500);
            }

            if (!settlementResult || settlementResult.ok !== true || !settlementResult.order) {
                console.error("Order settlement rejected:", settlementResult);
                const code = String(settlementResult?.code ?? "");
                const statusCode = code === "not_found" || code === "order_items_not_found" ? 404 : 400;
                return reply({
                    error: settlementResult?.error ?? "Payment settlement rejected",
                    payment_status: paymentStatus,
                    order_status: orderStatus,
                }, statusCode);
            }

            paymentStatus = String(settlementResult.order.payment_status ?? paymentStatus);
            orderStatus = String(settlementResult.order.status ?? orderStatus);
        }

        return reply({
            success: true,
            payment_status: paymentStatus,
            order_status: orderStatus,
            midtrans_status: midtransData.transaction_status,
            fraud_status: midtransData.fraud_status,
            raw: midtransData,
        });
    } catch (error) {
        console.error(error);
        return reply({error: "Internal server error"}, 500);
    }
});
