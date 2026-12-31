# frozen_string_literal: true

require 'securerandom'

require 'legion/extensions/agentic/executive/compass/version'
require 'legion/extensions/agentic/executive/compass/helpers/constants'
require 'legion/extensions/agentic/executive/compass/helpers/bearing'
require 'legion/extensions/agentic/executive/compass/helpers/magnetic_bias'
require 'legion/extensions/agentic/executive/compass/helpers/compass_engine'
require 'legion/extensions/agentic/executive/compass/runners/cognitive_compass'
require 'legion/extensions/agentic/executive/compass/client'

module Legion
  module Extensions
    module Agentic
      module Executive
        # Packages the local APIs for bearings and directional calibration.
        module Compass
        end
      end
    end
  end
end
