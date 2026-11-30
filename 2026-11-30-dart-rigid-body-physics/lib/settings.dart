/// Global tuning constants (same meaning as in Box2D).
library;

import 'dart:math' as m;

/// Collision and constraint tolerance (metres).
const double linearSlop = 0.005;

/// Skin around polygons so resting contacts persist (speculative margin).
const double polygonRadius = 2 * linearSlop;
const int maxPolygonVertices = 8;

/// Fattening of broadphase AABBs so slow bodies don't churn the tree.
const double aabbExtension = 0.1;
const double aabbMultiplier = 4.0;

/// Fraction of overlap resolved per position iteration.
const double baumgarte = 0.2;
const double maxLinearCorrection = 0.2;
const double maxAngularCorrection = 8.0 / 180.0 * m.pi;

/// Relative normal speed below which collisions are treated as inelastic.
const double velocityThreshold = 1.0;

/// Per-step motion clamps (prevent tunnelling blow-ups).
const double maxTranslation = 2.0;
const double maxRotation = 0.5 * m.pi;

/// The block solver falls back to single-point mode above this condition number.
const double maxConditionNumber = 1000.0;
