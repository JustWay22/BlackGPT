/*
 * BLACKGPT — brain.js
 * Бордовый нейронный мозг
 * 3D-анимация, свечение, нейронные связи,
 * движение частиц и реакция на курсор.
 * Без сторонних библиотек.
 *
 * Расположение: static/brain.js
 * HTML: <canvas id="brain"></canvas>
 * Подключение: <script src="/static/brain.js" defer></script>
 */

(() => {
    "use strict";

    function initBrain() {
        const canvas =
            document.getElementById("brain") ||
            document.getElementById("brainCanvas") ||
            document.getElementById("brain-canvas") ||
            document.querySelector(".brain-canvas");

        if (!canvas || !(canvas instanceof HTMLCanvasElement)) {
            console.warn("BLACKGPT: не найден canvas для мозга.");
            return;
        }

        if (canvas.dataset.brainInitialized === "true") return;

        const ctx = canvas.getContext("2d", {
            alpha: true
        });

        if (!ctx) return;

        canvas.dataset.brainInitialized = "true";

        const CONFIG = {
            desktopParticles: 1450,
            mobileParticles: 760,
            desktopDust: 90,
            mobileDust: 35,
            rotationSpeed: 0.00018,
            pulseSpeed: 0.0022,
            connectionDistance: 0.19,
            maxConnections: 4,
            mouseInfluence: 0.32,
            maxDpr: 2,
            colors: {
                primary: "172, 17, 56",
                secondary: "218, 33, 79",
                light: "255, 76, 115",
                highlight: "255, 160, 179",
                dark: "103, 8, 35",
                glow: "162, 9, 49"
            }
        };

        const TAU = Math.PI * 2;

        const reducedMotion = window.matchMedia(
            "(prefers-reduced-motion: reduce)"
        );

        let width = 0;
        let height = 0;
        let centerX = 0;
        let centerY = 0;
        let scale = 1;
        let dpr = 1;

        let particles = [];
        let connections = [];
        let dust = [];
        let renderOrder = [];

        let animationId = null;
        let visible = true;
        let mobile = window.innerWidth < 768;

        let rotation = -0.18;
        let lastTime = 0;
        let elapsed = 0;

        const mouse = {
            x: 0,
            y: 0,
            targetX: 0,
            targetY: 0,
            active: false
        };

        const random = (min, max) =>
            min + Math.random() * (max - min);

        const clamp = (value, min, max) =>
            Math.max(min, Math.min(max, value));

        const rgba = (color, alpha) =>
            `rgba(${color},${clamp(alpha, 0, 1)})`;

        function resize() {
            const rect = canvas.getBoundingClientRect();

            width = Math.max(1, rect.width || 420);
            height = Math.max(1, rect.height || 340);

            dpr = Math.min(
                window.devicePixelRatio || 1,
                CONFIG.maxDpr
            );

            canvas.width = Math.round(width * dpr);
            canvas.height = Math.round(height * dpr);

            ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

            centerX = width / 2;
            centerY = height / 2;

            scale = Math.min(width / 2.7, height / 2.45);

            const nextMobile = window.innerWidth < 768;

            if (nextMobile !== mobile) {
                mobile = nextMobile;
                generateBrain();
                generateDust();
            }
        }

        function createBrainPoint(side) {
            const u = random(0, TAU);
            const v = Math.acos(random(-1, 1));

            const sinV = Math.sin(v);

            let nx = Math.cos(u) * sinV;
            let ny = Math.cos(v);
            let nz = Math.sin(u) * sinV;

            const foldA = Math.sin(
                9 * nx +
                3.4 * Math.sin(5 * nz) +
                2.2 * ny
            );

            const foldB = Math.sin(
                12 * ny +
                2.5 * Math.cos(6 * nx) +
                3 * nz
            );

            const foldC = Math.cos(
                10 * nz +
                2 * Math.sin(7 * ny)
            );

            const folds =
                foldA * 0.045 +
                foldB * 0.035 +
                foldC * 0.026;

            const surface = Math.random() < 0.83;

            const radius = surface
                ? random(0.94, 1.02) + folds
                : random(0.46, 0.94) + folds * 0.5;

            let x = nx * 0.48 * radius;
            let y = ny * 0.77 * radius;
            let z = nz * 0.84 * radius;

            x += 0.49;

            x = Math.max(
                0.035 + 0.012 * Math.sin(nz * 12),
                x
            );

            x *= side;

            y += 0.075 * nz;
            y -= 0.045 * Math.cos(nx * 3);
            y += 0.03 * Math.sin(nz * 7);

            if (y > 0.3) {
                x *= 1 - (y - 0.3) * 0.25;
            }

            if (z > 0.25) {
                y -= 0.04 * z;
            }

            const bright = Math.random() < 0.105;

            return {
                x,
                y,
                z,
                side,
                surface,
                bright,
                phase: random(0, TAU),
                speed: random(0.55, 1.5),
                size: bright
                    ? random(1.2, 2.15)
                    : random(0.42, 1.12),
                alpha: random(0.45, 1),
                screenX: 0,
                screenY: 0,
                depth: 0,
                perspective: 1,
                intensity: 1,
                links: 0
            };
        }

        function createBrainStem() {
            const count = mobile ? 35 : 70;

            for (let i = 0; i < count; i++) {
                const t = Math.random();
                const angle = random(0, TAU);
                const radius = (0.14 - t * 0.07) *
                    random(0.4, 1);

                particles.push({
                    x: Math.cos(angle) * radius,
                    y: 0.48 + t * 0.43,
                    z: -0.2 + Math.sin(angle) *
                        radius - t * 0.12,
                    side: 0,
                    surface: true,
                    bright: Math.random() < 0.08,
                    phase: random(0, TAU),
                    speed: random(0.6, 1.4),
                    size: random(0.45, 1.05),
                    alpha: random(0.4, 0.85),
                    screenX: 0,
                    screenY: 0,
                    depth: 0,
                    perspective: 1,
                    intensity: 1,
                    links: 0
                });
            }
        }

        function generateBrain() {
            particles = [];
            connections = [];

            const count = mobile
                ? CONFIG.mobileParticles
                : CONFIG.desktopParticles;

            for (let i = 0; i < count; i++) {
                const side = i % 2 === 0 ? -1 : 1;
                particles.push(createBrainPoint(side));
            }

            createBrainStem();
            generateConnections();

            renderOrder = particles.slice();
        }

        function generateConnections() {
            const maxDistance = CONFIG.connectionDistance;
            const maxDistanceSquared =
                maxDistance * maxDistance;

            const cells = new Map();

            function getKey(x, y, z) {
                return `${x},${y},${z}`;
            }

            particles.forEach((point, index) => {
                const cx = Math.floor(point.x / maxDistance);
                const cy = Math.floor(point.y / maxDistance);
                const cz = Math.floor(point.z / maxDistance);

                const key = getKey(cx, cy, cz);

                if (!cells.has(key)) {
                    cells.set(key, []);
                }

                cells.get(key).push(index);
            });

            particles.forEach((a, i) => {
                const cx = Math.floor(a.x / maxDistance);
                const cy = Math.floor(a.y / maxDistance);
                const cz = Math.floor(a.z / maxDistance);

                const candidates = [];

                for (let dx = -1; dx <= 1; dx++) {
                    for (let dy = -1; dy <= 1; dy++) {
                        for (let dz = -1; dz <= 1; dz++) {
                            const key = getKey(
                                cx + dx,
                                cy + dy,
                                cz + dz
                            );

                            const bucket = cells.get(key);

                            if (!bucket) continue;

                            for (const j of bucket) {
                                if (j <= i) continue;

                                const b = particles[j];

                                const vx = a.x - b.x;
                                const vy = a.y - b.y;
                                const vz = a.z - b.z;

                                const distanceSquared =
                                    vx * vx +
                                    vy * vy +
                                    vz * vz;

                                if (
                                    distanceSquared <
                                    maxDistanceSquared
                                ) {
                                    candidates.push({
                                        index: j,
                                        distanceSquared
                                    });
                                }
                            }
                        }
                    }
                }

                candidates.sort(
                    (a, b) =>
                        a.distanceSquared -
                        b.distanceSquared
                );

                for (const candidate of candidates) {
                    if (a.links >= CONFIG.maxConnections) {
                        break;
                    }

                    const b = particles[candidate.index];

                    if (b.links >= CONFIG.maxConnections) {
                        continue;
                    }

                    const distance = Math.sqrt(
                        candidate.distanceSquared
                    );

                    connections.push({
                        a,
                        b,
                        strength: 1 - distance / maxDistance,
                        phase: random(0, TAU),
                        speed: random(0.3, 1.3),
                        signal: Math.random() < 0.045,
                        offset: Math.random()
                    });

                    a.links++;
                    b.links++;
                }
            });
        }

        function generateDust() {
            dust = [];

            const count = mobile
                ? CONFIG.mobileDust
                : CONFIG.desktopDust;

            for (let i = 0; i < count; i++) {
                dust.push({
                    x: random(-1.5, 1.5),
                    y: random(-1.15, 1.15),
                    size: random(0.3, 1.25),
                    speed: random(0.015, 0.065),
                    phase: random(0, TAU),
                    alpha: random(0.08, 0.42)
                });
            }
        }

        function drawBackgroundGlow(time) {
            const pulse = 0.92 + Math.sin(time * 0.0018) * 0.08;

            const gradient = ctx.createRadialGradient(
                centerX,
                centerY,
                0,
                centerX,
                centerY,
                scale * 1.3
            );

            gradient.addColorStop(
                0,
                rgba(CONFIG.colors.glow, 0.17 * pulse)
            );

            gradient.addColorStop(
                0.35,
                rgba(CONFIG.colors.primary, 0.105 * pulse)
            );

            gradient.addColorStop(
                0.7,
                rgba(CONFIG.colors.dark, 0.045 * pulse)
            );

            gradient.addColorStop(
                1,
                rgba(CONFIG.colors.dark, 0)
            );

            ctx.fillStyle = gradient;
            ctx.fillRect(0, 0, width, height);
        }

        function drawDust(time) {
            for (const point of dust) {
                const drift =
                    Math.sin(time * 0.0004 + point.phase) *
                    0.045;

                const x = centerX +
                    (point.x + drift) * scale;

                const y = centerY +
                    (
                        (
                            point.y -
                            time * 0.0001 * point.speed +
                            1.15
                        ) % 2.3 + 2.3
                    ) % 2.3 * scale -
                    1.15 * scale;

                const alpha = point.alpha * (
                    0.65 +
                    Math.sin(time * 0.001 + point.phase) *
                    0.35
                );

                ctx.beginPath();
                ctx.arc(x, y, point.size, 0, TAU);

                ctx.fillStyle = rgba(
                    CONFIG.colors.light,
                    alpha
                );

                ctx.fill();
            }
        }

        function projectParticles(time) {
            const angleY =
                Math.sin(rotation) * 0.46 +
                mouse.x * CONFIG.mouseInfluence;

            const angleX =
                -0.075 +
                Math.sin(time * 0.00037) * 0.045 -
                mouse.y * CONFIG.mouseInfluence;

            const cosY = Math.cos(angleY);
            const sinY = Math.sin(angleY);
            const cosX = Math.cos(angleX);
            const sinX = Math.sin(angleX);

            const breathing =
                1 + Math.sin(time * 0.0019) * 0.012;

            const floating =
                Math.sin(time * 0.00115) * scale * 0.023;

            for (const point of particles) {
                const vibration =
                    Math.sin(
                        time * 0.0012 * point.speed +
                        point.phase
                    ) * 0.005;

                const x = point.x *
                    (breathing + vibration);

                const y = point.y *
                    (breathing + vibration);

                const z = point.z *
                    (breathing + vibration);

                const rx = x * cosY - z * sinY;
                const rz = x * sinY + z * cosY;

                const ry = y * cosX - rz * sinX;
                const finalZ = y * sinX + rz * cosX;

                const perspective = 3.8 / (3.8 - finalZ);

                point.screenX =
                    centerX + rx * scale * perspective;

                point.screenY =
                    centerY +
                    ry * scale * perspective +
                    floating;

                point.depth = finalZ;
                point.perspective = perspective;

                point.intensity =
                    0.78 +
                    Math.sin(
                        time *
                        CONFIG.pulseSpeed *
                        point.speed +
                        point.phase
                    ) * 0.22;
            }
        }

        function drawConnections(time) {
            ctx.lineCap = "round";

            for (const connection of connections) {
                const { a, b, strength } = connection;

                const depth = clamp(
                    (a.depth + b.depth + 2) / 4,
                    0,
                    1
                );

                const pulse =
                    0.75 +
                    Math.sin(
                        time * 0.0015 *
                        connection.speed +
                        connection.phase
                    ) * 0.25;

                const alpha =
                    (0.075 + strength * 0.29) *
                    (0.35 + depth * 0.85) *
                    pulse;

                ctx.beginPath();

                ctx.moveTo(
                    a.screenX,
                    a.screenY
                );

                ctx.lineTo(
                    b.screenX,
                    b.screenY
                );

                ctx.lineWidth =
                    0.35 + depth * 0.55;

                ctx.strokeStyle = rgba(
                    depth > 0.58
                        ? CONFIG.colors.secondary
                        : CONFIG.colors.primary,
                    alpha
                );

                ctx.stroke();
            }
        }

        function drawSignals(time) {
            ctx.save();
            ctx.globalCompositeOperation = "lighter";

            for (const connection of connections) {
                if (!connection.signal) continue;

                const { a, b } = connection;

                const progress = (
                    time *
                    0.00035 *
                    connection.speed +
                    connection.offset
                ) % 1;

                const x =
                    a.screenX +
                    (b.screenX - a.screenX) *
                    progress;

                const y =
                    a.screenY +
                    (b.screenY - a.screenY) *
                    progress;

                const alpha =
                    Math.sin(progress * Math.PI) *
                    0.85;

                const radius = mobile ? 3 : 4.5;

                const glow = ctx.createRadialGradient(
                    x,
                    y,
                    0,
                    x,
                    y,
                    radius
                );

                glow.addColorStop(
                    0,
                    rgba(CONFIG.colors.highlight, alpha)
                );

                glow.addColorStop(
                    0.35,
                    rgba(CONFIG.colors.light, alpha * 0.6)
                );

                glow.addColorStop(
                    1,
                    rgba(CONFIG.colors.secondary, 0)
                );

                ctx.fillStyle = glow;

                ctx.beginPath();
                ctx.arc(x, y, radius, 0, TAU);
                ctx.fill();
            }

            ctx.restore();
        }

        function drawParticles() {
            renderOrder.sort(
                (a, b) => a.depth - b.depth
            );

            const sizeFactor = clamp(
                scale / 155,
                0.7,
                1.5
            );

            for (const point of renderOrder) {
                const depth = clamp(
                    (point.depth + 1) / 2,
                    0,
                    1
                );

                const radius =
                    point.size *
                    point.perspective *
                    sizeFactor *
                    (0.8 + depth * 0.35);

                const alpha =
                    point.alpha *
                    point.intensity *
                    (0.38 + depth * 0.7);

                if (point.bright && depth > 0.32) {
                    const glowRadius = radius * 5.5;

                    const glow = ctx.createRadialGradient(
                        point.screenX,
                        point.screenY,
                        0,
                        point.screenX,
                        point.screenY,
                        glowRadius
                    );

                    glow.addColorStop(
                        0,
                        rgba(
                            CONFIG.colors.light,
                            alpha * 0.65
                        )
                    );

                    glow.addColorStop(
                        0.4,
                        rgba(
                            CONFIG.colors.secondary,
                            alpha * 0.22
                        )
                    );

                    glow.addColorStop(
                        1,
                        rgba(
                            CONFIG.colors.primary,
                            0
                        )
                    );

                    ctx.beginPath();

                    ctx.arc(
                        point.screenX,
                        point.screenY,
                        glowRadius,
                        0,
                        TAU
                    );

                    ctx.fillStyle = glow;
                    ctx.fill();
                }

                let color;

                if (point.bright) {
                    color = CONFIG.colors.highlight;
                } else if (depth > 0.65) {
                    color = CONFIG.colors.light;
                } else if (depth > 0.38) {
                    color = CONFIG.colors.secondary;
                } else {
                    color = CONFIG.colors.primary;
                }

                ctx.beginPath();

                ctx.arc(
                    point.screenX,
                    point.screenY,
                    Math.max(0.25, radius),
                    0,
                    TAU
                );

                ctx.fillStyle = rgba(color, alpha);
                ctx.fill();
            }
        }

        function render(time) {
            ctx.clearRect(0, 0, width, height);

            drawBackgroundGlow(time);
            drawDust(time);

            projectParticles(time);

            ctx.save();

            ctx.globalCompositeOperation = "lighter";

            drawConnections(time);
            drawParticles();
            drawSignals(time);

            ctx.restore();
        }

        function animate(timestamp) {
            animationId = null;

            if (!visible || document.hidden) return;

            const delta = lastTime
                ? Math.min(timestamp - lastTime, 50)
                : 16;

            lastTime = timestamp;

            if (!reducedMotion.matches) {
                elapsed += delta;
                rotation += delta * CONFIG.rotationSpeed;

                mouse.x +=
                    (mouse.targetX - mouse.x) * 0.045;

                mouse.y +=
                    (mouse.targetY - mouse.y) * 0.045;
            }

            render(elapsed);

            if (!reducedMotion.matches) {
                animationId = requestAnimationFrame(animate);
            }
        }

        function startAnimation() {
            if (
                animationId !== null ||
                !visible ||
                document.hidden
            ) {
                return;
            }

            lastTime = 0;
            animationId = requestAnimationFrame(animate);
        }

        function stopAnimation() {
            if (animationId !== null) {
                cancelAnimationFrame(animationId);
                animationId = null;
            }
        }

        function handlePointer(event) {
            if (reducedMotion.matches) return;

            const rect = canvas.getBoundingClientRect();

            if (!rect.width || !rect.height) return;

            mouse.targetX = clamp(
                (
                    event.clientX -
                    rect.left -
                    rect.width / 2
                ) / rect.width,
                -1,
                1
            );

            mouse.targetY = clamp(
                (
                    event.clientY -
                    rect.top -
                    rect.height / 2
                ) / rect.height,
                -1,
                1
            );

            mouse.active = true;
        }

        function resetPointer() {
            mouse.targetX = 0;
            mouse.targetY = 0;
            mouse.active = false;
        }

        function handleResize() {
            resize();
            render(elapsed);
        }

        if (!canvas.style.width && canvas.clientWidth === 300) {
            canvas.style.width = "100%";
            canvas.style.maxWidth = "520px";
        }

        if (!canvas.style.height && canvas.clientHeight === 150) {
            canvas.style.height = "auto";
            canvas.style.aspectRatio = "5 / 4";
        }

        canvas.style.display = "block";
        canvas.style.marginInline = "auto";
        canvas.setAttribute("aria-hidden", "true");

        resize();
        generateBrain();
        generateDust();

        window.addEventListener(
            "pointermove",
            handlePointer,
            { passive: true }
        );

        window.addEventListener(
            "blur",
            resetPointer
        );

        document.documentElement.addEventListener(
            "pointerleave",
            resetPointer
        );

        window.addEventListener(
            "resize",
            handleResize,
            { passive: true }
        );

        document.addEventListener(
            "visibilitychange",
            () => {
                if (document.hidden) {
                    stopAnimation();
                } else {
                    startAnimation();
                }
            }
        );

        if ("ResizeObserver" in window) {
            const resizeObserver = new ResizeObserver(() => {
                const rect = canvas.getBoundingClientRect();

                if (
                    Math.abs(rect.width - width) > 0.5 ||
                    Math.abs(rect.height - height) > 0.5
                ) {
                    handleResize();
                }
            });

            resizeObserver.observe(canvas);
        }

        if ("IntersectionObserver" in window) {
            const observer = new IntersectionObserver(
                (entries) => {
                    visible = entries[0].isIntersecting;

                    if (visible) {
                        startAnimation();
                    } else {
                        stopAnimation();
                    }
                },
                {
                    threshold: 0.01
                }
            );

            observer.observe(canvas);
        }

        if (reducedMotion.addEventListener) {
            reducedMotion.addEventListener(
                "change",
                () => {
                    stopAnimation();
                    startAnimation();
                }
            );
        }

        render(0);
        startAnimation();
    }

    if (document.readyState === "loading") {
        document.addEventListener(
            "DOMContentLoaded",
            initBrain,
            { once: true }
        );
    } else {
        initBrain();
    }
})();