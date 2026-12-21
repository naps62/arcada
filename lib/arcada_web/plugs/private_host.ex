defmodule ArcadaWeb.Plugs.PrivateHost do
  @moduledoc """
  Answers 404 unless the request's `Host` is in the configured private-host list
  (`config :arcada, :private_hosts`, from `PRIVATE_HOSTS`, comma separated).

  Hides pages that are not public yet: they render on the VPN host and 404 on
  the public one, even for signed-in Authelia users. With no hosts configured
  every request is a 404 (fails closed). Launching a page means removing this
  plug from its route.

  Only `conn.host` is trusted; `X-Forwarded-Host` is ignored because the public
  host forwards client headers.
  """
  import Plug.Conn

  def init(opts), do: opts

  def call(conn, _opts) do
    if conn.host in Application.get_env(:arcada, :private_hosts, []) do
      conn
    else
      conn
      |> put_status(:not_found)
      |> Phoenix.Controller.put_root_layout(false)
      |> Phoenix.Controller.put_layout(false)
      |> Phoenix.Controller.put_view(html: ArcadaWeb.ErrorHTML)
      |> Phoenix.Controller.render(:"404")
      |> halt()
    end
  end
end
