import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/artsy_neighbor start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :artsy_neighbor, ArtsyNeighborWeb.Endpoint, server: true
end

if config_env() == :prod do
  # Production-specific runtime config here
  config :artsy_neighbor, ArtsyNeighborWeb.Endpoint,
    http: [port: String.to_integer(System.get_env("PORT", "4000"))]
end

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :artsy_neighbor, ArtsyNeighbor.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  # The site's address, without https:// (`fly.toml`, [env]). Phoenix
  # builds full links from it (the links in emails) and accepts live
  # pages only from it. Required on purpose, like the site password: an
  # empty or missing value must stop the app from starting, not send
  # every visitor to a wrong address.
  host = System.get_env("PHX_HOST")

  if host in [nil, ""] do
    raise """
    environment variable PHX_HOST is missing or empty.
    It is the site's address, e.g. localpalette.ca: set it in fly.toml
    under [env] (see docs/deploy.md, section 4.7).
    """
  end

  # Requests to any other address (www., the fly.dev one) are sent on
  # to this one (ArtsyNeighborWeb.Plugs.CanonicalHost).
  config :artsy_neighbor, :canonical_host, host

  config :artsy_neighbor, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  # Password on the whole site while it is a private deployment (see
  # ArtsyNeighborWeb.Plugs.SitePassword). Required on purpose: a forgotten
  # secret must stop the app from starting, not leave the site open.
  # Remove this block when the site launches publicly.
  site_username =
    System.get_env("SITE_USERNAME") ||
      raise """
      environment variable SITE_USERNAME is missing.
      The private deployment needs a site-wide username and password:
      fly secrets set SITE_USERNAME=... SITE_PASSWORD=...
      """

  site_password =
    System.get_env("SITE_PASSWORD") ||
      raise """
      environment variable SITE_PASSWORD is missing.
      The private deployment needs a site-wide username and password:
      fly secrets set SITE_USERNAME=... SITE_PASSWORD=...
      """

  config :artsy_neighbor, :site_password,
    username: site_username,
    password: site_password

  # The visitor's address for the rate limits: on Fly every request
  # comes through Fly's proxy, which puts it in this header
  # (ArtsyNeighborWeb.Plugs.ClientIp). Only trusted here, behind Fly.
  config :artsy_neighbor, :client_ip_header, "fly-client-ip"

  # Photo storage on Tigris (ArtsyNeighbor.Storage.S3, docs/tigris.md).
  # `fly storage create` sets BUCKET_NAME (our public bucket),
  # AWS_ENDPOINT_URL_S3 and the key (AWS_ACCESS_KEY_ID,
  # AWS_SECRET_ACCESS_KEY); we set PRIVATE_BUCKET_NAME ourselves.
  # All required: without them photos would silently go to the
  # machine's disk and vanish on the next deploy.
  require_env = fn name ->
    System.get_env(name) ||
      raise """
      environment variable #{name} is missing.
      Photo storage on Tigris needs it: see docs/tigris.md.
      """
  end

  public_bucket = require_env.("BUCKET_NAME")
  private_bucket = require_env.("PRIVATE_BUCKET_NAME")
  endpoint = URI.parse(require_env.("AWS_ENDPOINT_URL_S3"))

  config :ex_aws,
    access_key_id: require_env.("AWS_ACCESS_KEY_ID"),
    secret_access_key: require_env.("AWS_SECRET_ACCESS_KEY")

  # "auto" is Tigris' region (it's global). virtual_host: requests go to
  # https://<bucket>.t3.storage.dev/..., the style Tigris uses now.
  config :ex_aws, :s3,
    scheme: endpoint.scheme <> "://",
    host: endpoint.host,
    region: "auto",
    virtual_host: true

  config :artsy_neighbor, ArtsyNeighbor.Storage, backend: ArtsyNeighbor.Storage.S3

  # Where browsers load public photos from. PHOTOS_BASE_URL is for a
  # custom domain later (e.g. https://photos.<our domain>).
  config :artsy_neighbor, ArtsyNeighbor.Storage.S3,
    public_bucket: public_bucket,
    private_bucket: private_bucket,
    public_base_url:
      System.get_env("PHOTOS_BASE_URL") || "https://#{public_bucket}.t3.tigrisfiles.io"

  # The site's emails go out through Postmark (docs/mail.md, part 2).
  # POSTMARK_API_KEY is the Server API token of our Postmark server
  # (Postmark → the server → API Tokens), set with `fly secrets set`.
  # Required on purpose: without it every log-in link and confirmation
  # would fail, and nobody could sign up.
  # Trimmed: a space or line break copied along with the token would
  # make every send fail while the app starts normally.
  postmark_api_key = String.trim(System.get_env("POSTMARK_API_KEY", ""))

  if postmark_api_key == "" do
    raise """
    environment variable POSTMARK_API_KEY is missing or empty.
    The site sends its emails through Postmark: see docs/mail.md,
    part 2, for where the token is and how to set it.
    """
  end

  config :artsy_neighbor, ArtsyNeighbor.Mailer,
    adapter: Swoosh.Adapters.Postmark,
    api_key: postmark_api_key

  # The home page's hero work (see config.exs): its id in this database.
  # Not set: the picture shows with no credit and no link.
  if hero_id = System.get_env("HOME_HERO_PRODUCT_ID") do
    config :artsy_neighbor, :home_hero, product_id: String.to_integer(hero_id)
  end

  config :artsy_neighbor, ArtsyNeighborWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://hexdocs.pm/bandit/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :artsy_neighbor, ArtsyNeighborWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://hexdocs.pm/plug/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :artsy_neighbor, ArtsyNeighborWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.
end
