# -------- STAGE 1: Build the project --------
FROM maven:3.9.9-eclipse-temurin-21 AS builder

WORKDIR /app

# Copy pom first for caching dependencies
COPY pom.xml .
RUN mvn dependency:resolve dependency:resolve-plugins

# Copy source code and package the app
COPY src ./src
RUN mvn clean package -DskipTests

# -------- STAGE 2: Run the app --------
FROM openjdk:21-jdk AS runner

WORKDIR /app

# Copy jar from builder stage
COPY --from=builder /app/target/billing-service-0.0.1-SNAPSHOT.jar app.jar

# Expose the app port
EXPOSE 4001
EXPOSE 9001

# Run the jar
ENTRYPOINT ["java", "-jar", "app.jar"]
