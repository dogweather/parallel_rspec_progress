# frozen_string_literal: true

# Hard crash: skip Ruby's at_exit handlers, as a killed worker would.
warn "worker exploded"
exit! 2
