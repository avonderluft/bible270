# frozen_string_literal: true

module Bible270
  class ScriptureFramesController < ApplicationController
    THEME_PASSAGES = {
      'moonlight' => 'default:psalm-8-3-4',
      'cedar' => 'default:psalm-92-12-14',
      'papyrus' => 'default:revelation-5-9',
      'meadow' => 'default:matthew-6-28-30',
      'ocean' => 'default:psalm-95-5',
      'forest' => 'default:psalm-1-1-3-nkjv'
    }.freeze
    private_constant :THEME_PASSAGES
    def show
      response.set_header('Cache-Control', 'no-store')
      return head :not_acceptable unless request.format.json?

      exclude = params[:exclude] if params[:exclude].is_a?(String)
      frame = ScriptureFrames.random(exclude: exclude, reader: current_reader, session: session)
      return head :no_content unless frame

      render json: frame.to_h
    end

    def theme
      response.set_header('Cache-Control', 'no-store')
      return head :not_acceptable unless request.format.json?

      id = THEME_PASSAGES[params[:theme]]
      return head :not_found unless id

      frame = ScriptureFrames.enabled_default(id)
      return head :no_content unless frame

      render json: frame.to_h
    end
  end
end
