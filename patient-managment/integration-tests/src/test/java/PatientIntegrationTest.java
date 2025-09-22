import static io.restassured.RestAssured.given;
import static org.hamcrest.Matchers.notNullValue;
import static org.junit.jupiter.api.Assertions.assertTrue;

import io.restassured.RestAssured;
import io.restassured.response.Response;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;


public class PatientIntegrationTest {

    @BeforeAll
    static void setUp(){
        RestAssured.baseURI = "http://localhost:4004";
    }

    @Test
    public void shouldReturn429AfterLimitExceeded() throws InterruptedException {

        String token=getToken();
        int total=10;
        int toManyRequests=0;

        for(int i=0;i<=total;i++){
            Response response = given()
                    .header("Authorization","Bearer "+token)
                    .get("/api/patients");
            System.out.printf("Requested %d -> Status: %d%n",i,response.statusCode());

            if(response.statusCode()==429){
                toManyRequests++;
            }
            Thread.sleep(100);
        }

        assertTrue(toManyRequests >= 1,"Expected at least 1 request to be rate limited(429)");


    }

    private String getToken() {

        String loginPayload = """
          {
            "email": "testuser@test.com",
            "password": "password123"
          }
        """;

        String token = given()
                .contentType("application/json")
                .body(loginPayload)
                .when()
                .post("/auth/login")
                .then()
                .statusCode(200)
                .extract()
                .jsonPath()
                .get("token");
        return token;
    }

    @Test
    public void shouldReturnPatientsWithValidToken () {
        String loginPayload = """
          {
            "email": "testuser@test.com",
            "password": "password123"
          }
        """;

        String token = given()
                .contentType("application/json")
                .body(loginPayload)
                .when()
                .post("/auth/login")
                .then()
                .statusCode(200)
                .extract()
                .jsonPath()
                .get("token");

        given()
                .header("Authorization", "Bearer " + token)
                .when()
                .get("/api/patients")
                .then()
                .statusCode(200)
                .body("patients", notNullValue());
    }
}
