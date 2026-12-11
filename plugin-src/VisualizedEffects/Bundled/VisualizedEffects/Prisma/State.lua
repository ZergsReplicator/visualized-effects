--!strict

const Types = require("./Types")
const Signal = require("./Utility/Signal")
const Octree = require("./Utility/Octree")

const State = {
	AutoUpdateEnabled = true,
	MaxParticles = 10000,
	ParticleCount = 0,
	NextParticleId = 1,
	NextEmitterId = 1,
	ParticleOctree = Octree.new(256, 3),
	ParticleAdded = Signal.new() :: Types.Signal<Types.Particle>,
	ParticleRemoved = Signal.new() :: Types.Signal<Types.Particle>,
	
	Particles = {} :: {[number]: Types.Particle},
	Emitters = {} :: {[number]: Types.Emitter},
	TaggedInstances = {} :: {[Instance]: Types.Emitter}
}

return State
