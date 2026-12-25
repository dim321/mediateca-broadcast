# frozen_string_literal: true

# == Schema Information
#
# Table name: media_assets
#
#  id                      :bigint           not null, primary key
#  content_kind            :string           not null
#  content_type            :string           not null
#  content_validated_at    :datetime
#  duration_ms             :integer
#  duration_seconds        :integer
#  metadata                :jsonb            not null
#  orientation             :string           default("portrait"), not null
#  processing_status       :string           default("pending"), not null
#  strip_audio             :boolean          default(TRUE), not null
#  visibility              :string           not null
#  created_at              :datetime         not null
#  updated_at              :datetime         not null
#  content_validated_by_id :bigint
#  organization_id         :bigint           not null
#  uploaded_by_id          :bigint
#
# Indexes
#
#  index_media_assets_on_content_type                           (content_type)
#  index_media_assets_on_content_validated_by_id                (content_validated_by_id)
#  index_media_assets_on_organization_id                        (organization_id)
#  index_media_assets_on_organization_id_and_created_at         (organization_id,created_at DESC)
#  index_media_assets_on_organization_id_and_processing_status  (organization_id,processing_status)
#  index_media_assets_on_uploaded_by_id                         (uploaded_by_id)
#  index_media_assets_on_visibility                             (visibility)
#
# Foreign Keys
#
#  fk_rails_...  (content_validated_by_id => users.id) ON DELETE => nullify
#  fk_rails_...  (organization_id => organizations.id)
#  fk_rails_...  (uploaded_by_id => users.id) ON DELETE => nullify
#
class MediaAsset < ApplicationRecord
  def self.ransackable_attributes(_auth_object = nil)
    %w[id content_kind content_type content_validated_at duration_seconds processing_status visibility created_at updated_at organization_id uploaded_by_id content_validated_by_id]
  end

  def self.ransackable_associations(_auth_object = nil)
    %w[organization]
  end

  def self.ransackable_scopes(_auth_object = nil)
    %i[filename_cont content_validated_eq]
  end

  def self.ransackable_scopes_skip_sanitize_args
    ransackable_scopes
  end

  scope :filename_cont, lambda { |query|
    term = query.to_s.strip
    return all if term.blank?

    pattern = "%#{klass.sanitize_sql_like(term)}%"
    where(<<~SQL.squish, pattern)
      EXISTS (
        SELECT 1
        FROM active_storage_attachments
        INNER JOIN active_storage_blobs
          ON active_storage_blobs.id = active_storage_attachments.blob_id
        WHERE active_storage_attachments.record_type = 'MediaAsset'
          AND active_storage_attachments.name = 'file'
          AND active_storage_attachments.record_id = media_assets.id
          AND active_storage_blobs.filename ILIKE ?
      )
    SQL
  }

  scope :content_validated_eq, lambda { |value|
    case value.to_s
    when "validated"
      where.not(content_validated_at: nil).where.not(content_validated_by_id: nil)
    when "not_validated"
      where("media_assets.content_validated_at IS NULL OR media_assets.content_validated_by_id IS NULL")
    else
      all
    end
  }

  MAX_FILE_SIZE = 1.gigabyte

  belongs_to :organization
  belongs_to :uploaded_by, class_name: "User", optional: true
  belongs_to :content_validated_by, class_name: "User", optional: true, inverse_of: :content_validated_media_assets

  # Referencing rows go with the asset. Parents stay: rotations, service themes,
  # advertising orders, and playlists. Orders only clear media_asset_id.
  # delete_all skips validations so a stale row cannot block the delete.
  # Database FKs stay ON DELETE RESTRICT; children are removed first.
  # Capture regen targets before delete_all removes the rows that point here.
  before_destroy :remember_playlist_regen_targets, prepend: true

  has_many :rotation_items, dependent: :delete_all
  has_many :rotations, through: :rotation_items
  has_many :play_logs, dependent: :delete_all
  has_many :advertising_orders, dependent: :nullify
  has_many :playlist_items, dependent: :delete_all

  after_commit :enqueue_playlist_regen_after_destroy, on: :destroy

  has_one_attached :file
  has_one_attached :preview
  has_one_attached :broadcast_file

  ALLOWED_CONTENT_TYPES = {
    "video/mp4" => "video",
    "video/webm" => "video",
    "video/mpeg" => "video",
    "video/mpg" => "video",
    "video/x-mpeg" => "video",
    "video/quicktime" => "video",
    "image/png" => "image",
    "image/jpeg" => "image",
    "image/jpg" => "image",
    "image/gif" => "image",
    "image/webp" => "image",
    "audio/mpeg" => "audio",
    "audio/mp3" => "audio",
    "audio/wav" => "audio",
    "audio/x-wav" => "audio",
    "application/pdf" => "document",
    "application/vnd.ms-powerpoint" => "presentation",
    "application/vnd.openxmlformats-officedocument.presentationml.presentation" => "presentation"
  }.freeze

  enum :processing_status, {
    pending: "pending",
    processing: "processing",
    ready: "ready",
    failed: "failed"
  }, default: :pending

  scope :ready, -> { where(processing_status: :ready) }

  enum :content_kind, {
    video: "video",
    audio: "audio",
    image: "image",
    document: "document",
    presentation: "presentation"
  }

  # No Ruby default: LK upload must choose explicitly (DB default only backfills legacy rows).
  enum :content_type, {
    own: "own",
    commercial: "commercial",
    neutral: "neutral",
    service: "service"
  }, prefix: true

  def self.cabinet_content_types
    content_types.keys - %w[service]
  end

  # Catalog sharing (R12/KTD9). prefix avoids clashing with belongs_to :organization.
  enum :visibility, {
    organization: "organization",
    network: "network"
  }, prefix: true

  # Target broadcast canvas (Screen#orientation). Chosen on upload; drives TsEncoder.
  enum :orientation, {
    portrait: "portrait",
    landscape: "landscape"
  }, default: :portrait

  validates :organization, presence: true
  validates :content_kind, presence: true, on: :create
  validates :content_type, presence: true
  validates :visibility, presence: true
  validates :orientation, presence: true
  validate :file_must_be_present_and_allowed, on: :create
  validate :file_size_within_limit, on: :create

  before_validation :assign_content_kind_from_file, on: :create

  after_create_commit :enqueue_metadata_processing

  after_update_commit :broadcast_card_refresh, if: :should_broadcast_card_refresh?
  after_update_commit :enqueue_rotation_regen, if: :should_enqueue_rotation_regen?
  after_update_commit :enqueue_finalize_neutral_theme_upload, if: :should_enqueue_finalize_neutral_theme_upload?

  def display_duration
    return nil if duration_seconds.blank?

    duration_seconds
  end

  def content_validated?
    content_validated_at.present? && content_validated_by_id.present?
  end

  def broadcast_ready?
    return false unless ready?
    return true unless video?

    broadcast_file.attached?
  end

  def broadcast_delivery_attachment
    return unless ready?
    return broadcast_file if video? && broadcast_file.attached?
    return if video?

    file if file.attached?
  end

  private

  def remember_playlist_regen_targets
    @playlist_regen_rotation_ids = rotation_items.distinct.pluck(:rotation_id)
    playlist_ids = Playlist.joins(:items).where(playlist_items: { media_asset_id: id }).distinct.pluck(:id)
    @playlist_regen_station_ids = Playlist.where(id: playlist_ids).distinct.pluck(:station_id)
    Playlist.where(id: playlist_ids).current.update_all(
      [ "fingerprint = NULL, version = version + 1, updated_at = ?", Time.current ]
    )
  end

  def enqueue_playlist_regen_after_destroy
    rotation_ids = Array(@playlist_regen_rotation_ids)
    station_ids = Array(@playlist_regen_station_ids)
    return if rotation_ids.empty? && station_ids.empty?

    Rotation.where(id: rotation_ids).find_each { |rotation| Playlists::EnqueueRegen.from_rotation(rotation) }
    Station.where(id: station_ids).includes(:location).find_each do |station|
      Playlists::EnqueueRegen.from_station(station)
    end
  end

  def file_must_be_present_and_allowed
    errors.add(:file, :blank) unless file.attached?
    return if errors[:file].any?

    return if ALLOWED_CONTENT_TYPES.key?(file.content_type)

    errors.add(:file, :unsupported_type)
  end

  def file_size_within_limit
    return unless file.attached?
    return if file.byte_size <= MAX_FILE_SIZE

    errors.add(:file, :too_large, max_size: MAX_FILE_SIZE)
  end

  def assign_content_kind_from_file
    return unless file.attached?

    kind = ALLOWED_CONTENT_TYPES[file.content_type]
    self.content_kind = kind if kind.present?
  end

  def enqueue_metadata_processing
    ProcessMediaMetadataJob.perform_later(id)
  end

  def became_ready_service_clip?
    content_type_service? && saved_change_to_processing_status? && ready?
  end

  def should_enqueue_rotation_regen?
    became_ready_service_clip? || saved_change_to_duration_ms? || unmeasured_duration_seconds_changed?
  end

  def unmeasured_duration_seconds_changed?
    duration_ms.nil? && saved_change_to_duration_seconds?
  end

  def enqueue_rotation_regen
    rotations.distinct.find_each { |rotation| Playlists::EnqueueRegen.from_rotation(rotation) }
  end

  def should_enqueue_finalize_neutral_theme_upload?
    return false unless saved_change_to_processing_status?
    return false unless ready?
    return false unless content_type_neutral?
    return false unless metadata[ServiceThemes::FinalizeNeutralUpload::INTENT_KEY].present?

    true
  end

  def enqueue_finalize_neutral_theme_upload
    ServiceThemes::FinalizeNeutralUploadJob.perform_later(id)
  end

  def should_broadcast_card_refresh?
    saved_change_to_processing_status? ||
      saved_change_to_duration_seconds? ||
      saved_change_to_metadata?
  end

  def broadcast_card_refresh
    # Synchronous broadcast: fast assets (audio/image) finish during the upload
    # redirect/navigation window; later jobs often fire with no Cable subscribers.
    broadcast_replace_to [ organization, :media_library ],
      target: ActionView::RecordIdentifier.dom_id(self, :card),
      partial: "media_assets/media_asset",
      locals: { media_asset: self }

    broadcast_processing_status
    broadcast_processing_flash if should_broadcast_processing_flash?
  end

  def broadcast_processing_status
    return unless saved_change_to_processing_status?

    broadcast_update_to [ organization, :media_library ],
      target: ActionView::RecordIdentifier.dom_id(self, :processing_status),
      html: I18n.t("enums.media_asset.processing_status.#{processing_status}")
  end

  def should_broadcast_processing_flash?
    return false unless saved_change_to_processing_status?

    ready? || failed?
  end

  def broadcast_processing_flash
    type = failed? ? :alert : :notice
    key = failed? ? "media_assets.create.failed" : "media_assets.create.ready"

    broadcast_update_to [ organization, :media_library ],
      target: "flash",
      partial: "shared/flash_alert",
      locals: { type: type, message: I18n.t(key) }
  end
end
