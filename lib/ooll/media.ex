defmodule Ooll.Media do
  @moduledoc """
  Image uploads: validated, auto-rotated, EXIF/metadata stripped and resized to
  lightweight WebP variants. Stored on a local volume (UPLOADS_DIR, served at
  /uploads) or any S3-compatible bucket (R2, MinIO, S3) when S3_* is set.

  Keys look like `i/ab12cd34ef56...`; variants are `<key>/<width>.webp`.
  """
  require Logger

  @input_widths [480, 960, 1600]
  @avatar_widths [96, 256]
  @cover_widths [640, 1280]
  @allowed ~w(.jpg .jpeg .png .webp .gif .heic .avif)

  def allowed_exts, do: @allowed
  def max_bytes, do: (Application.get_env(:ooll, :app)[:max_upload_mb] || 8) * 1_000_000

  def widths(:input), do: @input_widths
  def widths(:avatar), do: @avatar_widths
  def widths(:cover), do: @cover_widths

  @doc "Process a temp upload path into stored variants. Returns {:ok, %{key, width, height}}."
  def store(path, kind) when kind in [:input, :avatar, :cover] do
    with {:ok, img} <- open(path),
         {:ok, img} <- Image.autorotate(img) |> unwrap_rotate(),
         key <- new_key(kind),
         :ok <- write_variants(img, key, kind),
         :ok <- write_og(img, key, kind) do
      {:ok, %{key: key, width: Image.width(img), height: Image.height(img)}}
    else
      {:error, reason} ->
        Logger.warning("image processing failed: #{inspect(reason)}")
        {:error, :invalid_image}
    end
  end

  defp unwrap_rotate({:ok, {img, _flags}}), do: {:ok, img}
  defp unwrap_rotate({:ok, img}), do: {:ok, img}
  defp unwrap_rotate(other), do: other

  defp open(path) do
    case File.stat(path) do
      {:ok, %{size: size}} when size > 0 ->
        if size > max_bytes(), do: {:error, :too_large}, else: Image.open(path, access: :random)

      _ ->
        {:error, :empty}
    end
  end

  defp new_key(kind) do
    prefix = %{input: "i", avatar: "a", cover: "c"}[kind]
    "#{prefix}/" <> Base.encode32(:crypto.strong_rand_bytes(10), case: :lower, padding: false)
  end

  defp write_variants(img, key, kind) do
    Enum.reduce_while(widths(kind), :ok, fn w, :ok ->
      result =
        if kind == :avatar do
          Image.thumbnail(img, w, crop: :attention, height: w)
        else
          if Image.width(img) > w, do: Image.thumbnail(img, w), else: {:ok, img}
        end

      with {:ok, resized} <- result,
           {:ok, binary} <-
             Image.write(resized, :memory, suffix: ".webp", quality: 78, strip_metadata: true),
           :ok <- put("#{key}/#{w}.webp", binary) do
        {:cont, :ok}
      else
        err -> {:halt, err}
      end
    end)
  end

  # A JPEG variant for link previews (WhatsApp/LinkedIn handle JPEG best).
  defp write_og(_img, _key, :avatar), do: :ok

  defp write_og(img, key, _kind) do
    with {:ok, resized} <- Image.thumbnail(img, 1200, crop: :attention, height: 630),
         {:ok, bin} <-
           Image.write(resized, :memory, suffix: ".jpg", quality: 80, strip_metadata: true) do
      put("#{key}/og.jpg", bin, "image/jpeg")
    end
  end

  def og_url(nil), do: nil
  def og_url(key), do: base() <> "/#{key}/og.jpg"

  @doc "Public URL for a key and width (falls back to the closest variant)."
  def url(nil, _kind, _w), do: nil

  def url(key, kind, w) do
    width = Enum.min_by(widths(kind), &abs(&1 - w))
    base() <> "/#{key}/#{width}.webp"
  end

  def srcset(key, kind) do
    Enum.map_join(widths(kind), ", ", &"#{url(key, kind, &1)} #{&1}w")
  end

  defp base do
    case storage() do
      :s3 -> s3_cfg()[:public_url] || "#{s3_cfg()[:endpoint]}/#{s3_cfg()[:bucket]}"
      _ -> "/uploads"
    end
  end

  def storage, do: Application.get_env(:ooll, :app)[:storage] || :local
  defp s3_cfg, do: Application.get_env(:ooll, :app)[:s3] || []
  def uploads_dir, do: Application.get_env(:ooll, :app)[:uploads_dir]

  defp put(path, binary, type \\ "image/webp") do
    case storage() do
      :s3 ->
        cfg = s3_cfg()

        Req.put("#{cfg[:endpoint]}/#{cfg[:bucket]}/#{path}",
          body: binary,
          headers: [
            {"content-type", type},
            {"cache-control", "public, max-age=31536000, immutable"}
          ],
          aws_sigv4: [
            service: :s3,
            region: cfg[:region],
            access_key_id: cfg[:access_key_id],
            secret_access_key: cfg[:secret_access_key]
          ],
          retry: :transient
        )
        |> case do
          {:ok, %{status: s}} when s in 200..299 -> :ok
          other -> {:error, {:s3_put_failed, other}}
        end

      _ ->
        full = Path.join(uploads_dir(), path)
        File.mkdir_p!(Path.dirname(full))
        File.write(full, binary)
    end
  end

  def delete(nil), do: :ok

  def delete(key) do
    case storage() do
      :s3 -> :ok
      _ -> File.rm_rf(Path.join(uploads_dir(), key)) && :ok
    end
  end
end
