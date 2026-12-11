--!strict

const Container = require("./Utility/Container")
const Cache = require("./Utility/Cache")
const Signal = require("./Utility/Signal")
const Octree = require("./Utility/Octree")

export type Emitter = {
	Emit: (self: Emitter, particleCount: number?, _cframe: CFrame?, _size: Vector3?, _step: number?) -> {Particle},
	Update: (self: Emitter, deltaTime: number, _ignoreTimeScale: boolean?) -> (),
	Clear: (self: Emitter) -> (),
	GetEmissionOffset: (self: Emitter) -> CFrame,
	GetParticles: () -> {Particle},
	ForEachParticleInBounds: (self: Emitter, cframe: CFrame, size: Vector3, callback: (Particle) -> ()) -> (),
	ForEachParticleInRadius: (self: Emitter, position: Vector3, radius: number, callback: (Particle) -> ()) -> (),
	SetTemplate: (self: Emitter, template: BasePart | Model | Attachment) -> (),
	SetDirectory: (self: Emitter, Directory: Instance?) -> (),
	AddForce: (self: Emitter, config: ForceConfig) -> Force,
	RemoveForce: (self: Emitter, force: Force) -> (),
	Destroy: (self: Emitter) -> (),

	Adornee: BasePart | Attachment | Bone?,
	Directory: Instance?,
	Template: BasePart | Model | Attachment,
	EmitterCFrame: CFrame?,
	EmitterSize: Vector3?,
	EmissionDirection: Enum.NormalId,
	Shape: Enum.ParticleEmitterShape | (size: Vector3, style: Enum.ParticleEmitterShapeStyle, partial: number) -> CFrame,
	ShapeStyle: Enum.ParticleEmitterShapeStyle,
	ShapeInOut: Enum.ParticleEmitterShapeInOut,
	ShapePartial: number,
	
	Color: Color3 | ColorSequence?,
	Size: Vector3 | number | NumberSequence | {number | NumberSequence}?,
	Reflectance: number | NumberSequence?,
	Transparency: number | NumberSequence?,
	
	Enabled: boolean,
	Rate: number | NumberRange,
	Amount: number | NumberRange,
	Lifetime: number | NumberRange,
	Speed: number | NumberRange,
	Rotation: Vector3 | {number | NumberRange},
	RotSpeed: Vector3 | {number | NumberRange},
	SpreadAngle: Vector2,
	
	Acceleration: Vector3,
	FaceVelocity: boolean,
	LookAt: BasePart | Attachment | Camera | CFrame | Vector3?,
	LookAngle: CFrame,
	LookStrength: number,
	
	Drag: number,
	RotDrag: number,
	LockedToPart: boolean,
	IgnoreAdorneeRotation: boolean,
	TimeScale: number,
	VelocityInheritance: number,
	WindAffectsDrag: boolean,
	GravityInfluence: number,
	
	CollisionsEnabled: boolean,
	CollisionParams: RaycastParams?,
	Elasticity: number,
	Friction: number,
	
	OnTransform: ((particle: Particle, cframe: CFrame) -> CFrame?)?,
	
	OnUpdate: ((
		particle: Particle,
		cframe: CFrame,
		velocity: Vector3,
		size: Vector3 | number?
		) -> (CFrame?, Vector3?, Vector3 | number?)
	)?,
	
	OnVisualUpdate: ((
		particle: Particle,
		color: Color3?,
		reflectance: number?,
		transparency: number?
		) -> (Color3?, number?, number?)
	)?,
	
	ParticleAdded: Signal.Signal<Particle>,
	ParticleRemoved: Signal.Signal<Particle>,
	
	EmissionCullingEnabled: boolean,
	AdaptiveEmissionEnabled: boolean,
	MaxEmissionDistance: number?,
	
	ParticleCullingEnabled: boolean,
	AdaptiveFramerateEnabled: boolean,
	Framerate: number,
	CacheEnabled: boolean,
	
	Id: number,
	
	_Particles: {Particle},
	_Forces: {Force},
	_Container: Container.Container?,
	_Cache: Cache.Cache?,
	_Connections: {RBXScriptConnection},
	
	_EmitProgress: number,
	_NextEmit: number,
	_LastRate: number | NumberRange,
}

export type EmitterConfig = {
	EmitterCFrame: CFrame?,
	EmitterSize: Vector3?,
	EmissionDirection: Enum.NormalId?,
	Shape: Enum.ParticleEmitterShape | (size: Vector3, style: Enum.ParticleEmitterShapeStyle, partial: number) -> CFrame,
	ShapeStyle: Enum.ParticleEmitterShapeStyle?,
	ShapeInOut: Enum.ParticleEmitterShapeInOut?,
	ShapePartial: number?,
	
	Enabled: boolean?,
	Rate: number | NumberRange?,
	Amount: number | NumberRange?,
	TimeScale: number?,
	
	EmissionCullingEnabled: boolean?,
	AdaptiveEmissionEnabled: boolean?,
	MaxEmissionDistance: number?,
	
	Color: Color3 | ColorSequence?,
	Size: Vector3 | number | NumberSequence | {number | NumberSequence}?,
	Reflectance: number | NumberSequence?,
	Transparency: number | NumberSequence?,

	Adornee: BasePart | Attachment | Bone?,
	Directory: Instance?,
	Template: BasePart | Model | Attachment?,
	Lifetime: number?,

	Speed: number | NumberRange?,
	Rotation: Vector3 | {NumberRange}?,
	RotSpeed: Vector3?,
	SpreadAngle: Vector2?,

	Acceleration: Vector3?,
	FaceVelocity: boolean?,
	LookAt: BasePart | Attachment | Camera | CFrame | Vector3?,
	LookAngle: CFrame?,
	LookStrength: number?,

	Drag: number?,
	RotDrag: number?,
	LockedToPart: boolean?,
	IgnoreAdorneeRotation: boolean?,
	VelocityInheritance: number?,
	WindAffectsDrag: boolean?,
	GravityInfluence: number?,

	CollisionsEnabled: boolean?,
	CollisionParams: RaycastParams?,
	Elasticity: number?,
	Friction: number?,

	OnTransform: ((self: Particle, cframe: CFrame) -> CFrame?)?,
	
	OnUpdate: ((
		self: Particle,
		cframe: CFrame,
		velocity: Vector3,
		size: Vector3 | number?
		) -> (CFrame?, Vector3?, Vector3 | number?)
	)?,
	
	OnVisualUpdate: ((
		self: Particle,
		color: Color3?,
		reflectance: number?,
		transparency: number?
		) -> (Color3?, number?, number?)
	)?,

	ParticleCullingEnabled: boolean?,
	AdaptiveFramerateEnabled: boolean?,
	Framerate: number?,
	CacheEnabled: boolean?,
	[keyof<EmitterConfig>]: any,
}

export type Particle = {
	MoveTo: (self: Particle, cframe: CFrame) -> (),
	Update: (self: Particle, deltaTime: number, _ignoreTimeScale: boolean?) -> (),
	VisualUpdate: (self: Particle) -> (),
	AddForce: (self: Particle, config: ForceConfig) -> Force,
	RemoveForce: (self: Particle, force: Force) -> (),
	Destroy: (self: Particle) -> (),
	
	Instance: BasePart | Model | Attachment,
	Color: Color3 | ColorSequence?,
	Size: Vector3 | number | NumberSequence | {number | NumberSequence}?,
	Reflectance: number | NumberSequence?,
	Transparency: number | NumberSequence?,
	
	Adornee: BasePart | Attachment | Bone?,
	Emitter: Emitter?,
	Lifetime: number,
	
	CFrame: CFrame,
	Position: Vector3,
	Velocity: Vector3,
	RotSpeed: Vector3,
	
	Acceleration: Vector3,
	FaceVelocity: boolean,
	LookAt: BasePart | Attachment | Camera | CFrame | Vector3?,
	LookAngle: CFrame,
	LookStrength: number,
	
	Drag: number,
	RotDrag: number,
	LockedToPart: boolean,
	IgnoreAdorneeRotation: boolean,
	TimeScale: number,
	WindAffectsDrag: boolean,
	GravityInfluence: number,
	
	CollisionsEnabled: boolean,
	CollisionParams: RaycastParams?,
	Elasticity: number,
	Friction: number,

	OnTransform: ((self: Particle, cframe: CFrame) -> CFrame?)?,
	
	OnUpdate: ((
		self: Particle,
		cframe: CFrame,
		velocity: Vector3,
		size: Vector3 | number?
		) -> (CFrame?, Vector3?, Vector3 | number?)
	)?,
	
	OnVisualUpdate: ((
		self: Particle,
		color: Color3?,
		reflectance: number?,
		transparency: number?
		) -> (Color3?, number?, number?)
	)?,
	
	Collided: Signal.Signal<RaycastResult>,
	Destroyed: Signal.Signal<>,
	
	ParticleCullingEnabled: boolean,
	AdaptiveFramerateEnabled: boolean,
	Framerate: number,
	
	Id: number,
	CreationTime: number,
	ElapsedTime: number,
	
	_Class: "BasePart" | "Model" | "Attachment",
	_PrimaryPart: BasePart?,
	_Bone: Bone?,
	_Container: Container.Container,
	_Cache: Cache.Cache?,
	_Forces: {Force},
	_Node: Node?,
	_isInViewportFrame: boolean,
	_OriginalProperties: {[BasePart]: {[keyof<Instance>]: any}},
	
	_LastElapsedTime: number,
	_LastCFrame: CFrame?,
	_LastAdorneeCFrame: CFrame?,
	_LastSize: Vector3 | number,
	_LastColor: Color3?,
	_LastReflectance: number?,
	_LastTransparency: number?,
	_LastCollisionRadius: number?,
	
	_NextUpdate: number,
	_VectorSize: Vector3,
	_Radius: number,
	_BaseExtents: Vector3?,
	_Scale: number?,
	_VisualUpdateScheduled: boolean,
	_isDestroyed: boolean
}

export type Force = {
	ApplyAt: (
		self: Force,
		position: Vector3,
		velocity: Vector3,
		acceleration: Vector3,
		deltaTime: number,
		alpha: number
	) -> (Vector3, Vector3),
	
	Type: "Linear" | "Angular",
	Origin: BasePart | Vector3,
	Strength: number | NumberSequence,
	Radius: number,
	RadiusLimitEnabled: boolean,
	EasingStyle: Enum.EasingStyle | NumberSequence | ((alpha: number) -> number)?,
	EasingDirection: Enum.EasingDirection
}

export type ForceConfig = {
	Type: "Linear" | "Angular"?,
	Origin: BasePart | Vector3,
	Strength: number | NumberSequence?,
	Radius: number?,
	RadiusLimitEnabled: boolean?,
	EasingStyle: Enum.EasingStyle | NumberSequence | ((alpha: number) -> number)?,
	EasingDirection: Enum.EasingDirection?
}

export type Signal<T...> = Signal.Signal<T...>
export type Octree = Octree.Octree
export type Node = Octree.Node

return nil
