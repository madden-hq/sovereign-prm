Deno.serve(
  () =>
    new Response(JSON.stringify({ error: "This endpoint is disabled" }), {
      status: 403,
      headers: {
        "Content-Type": "application/json",
        "Access-Control-Allow-Origin": "*",
        "Access-Control-Allow-Headers":
          "authorization, apikey, content-type, x-client-info",
      },
    }),
);
